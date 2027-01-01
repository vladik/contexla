defmodule Contexla.Platform.Intelligence.Tools do
  @moduledoc """
  Central tool registry for AI agents.

  Provides tool specs (for LLM context) and dispatch (for executing tool calls).
  Used by Intelligence.Runner, AgentLive, background agents, and McpController.

  Tool names exposed to providers use the double-underscore alias convention:
  dots and slashes in canonical IDs are replaced with __ (e.g. website_health.get_status
  becomes website_health__get_status). Canonical IDs are preserved internally, in
  stored approvals, runs, audit, and all Application APIs.
  """

  alias Contexla.Platform.{Operations, Applications, Connections, Identity, Tools}
  alias Contexla.Platform.Applications.Services
  alias Contexla.Platform.Intelligence.Approvals
  alias Contexla.Platform.Identity.UserContext
  alias Contexla.Platform.BundleRegistry
  alias Contexla.Platform.Validators.JsonSchema

  @doc """
  Returns all tool specs for the given ctx with exposed alias names.
  Format: [%{name: string, description: string, input_schema: map}]
  """
  @spec specs(UserContext.t()) :: [map()]
  def specs(%UserContext{} = ctx) do
    case Identity.refresh_user_context(ctx) do
      {:ok, current} ->
        raw_specs(current)
        |> dedup_aliases()
        |> Enum.map(fn spec -> %{spec | name: to_alias(spec.name)} end)

      {:error, :unauthenticated} ->
        []
    end
  end

  @doc """
  Dispatches a tool call by exposed alias name. Looks up the canonical ID from the
  full catalog before dispatching — unadvertised canonical names are never accepted.
  Returns {:ok, result_text}, {:error, error_text}, or {:pending_approval, request_id}.
  """
  @spec dispatch(UserContext.t(), String.t(), map(), keyword()) ::
          {:ok, String.t()} | {:error, String.t()} | {:pending_approval, String.t()}
  def dispatch(%UserContext{} = ctx, alias_name, input, opts \\ []) do
    case Identity.refresh_user_context(ctx) do
      {:ok, current} -> dispatch_active(current, alias_name, input, opts)
      {:error, :unauthenticated} -> {:error, "Authentication required"}
    end
  end

  defp dispatch_active(ctx, alias_name, input, opts) do
    spec_map =
      raw_specs(ctx)
      |> dedup_aliases()
      |> Map.new(fn spec -> {to_alias(spec.name), spec} end)

    case Map.fetch(spec_map, alias_name) do
      {:ok, spec} ->
        case JsonSchema.validate(input, spec.input_schema) do
          :ok ->
            dispatch_canonical(ctx, spec.name, input, opts)

          {:error, detail} ->
            {:error, "Invalid arguments: #{format_schema_error(detail)}"}
        end

      :error ->
        {:error, "Unknown tool: #{alias_name}"}
    end
  end

  defp format_schema_error(%{missing: keys}), do: "missing required #{Enum.join(keys, ", ")}"
  defp format_schema_error(%{unexpected: keys}), do: "unexpected fields #{Enum.join(keys, ", ")}"
  defp format_schema_error(%{expected: type, path: path}), do: "expected #{type} at #{path}"
  defp format_schema_error(other), do: inspect(other)

  # --- Raw specs (canonical names) ---

  defp raw_specs(ctx) do
    platform_specs() ++ application_specs(ctx) ++ tool_package_specs()
  end

  def dedup_aliases(specs) do
    counts = Enum.frequencies_by(specs, &to_alias(&1.name))

    collisions = Map.filter(counts, fn {_, n} -> n > 1 end)

    unless map_size(collisions) == 0 do
      require Logger

      for {al, _} <- collisions do
        names = specs |> Enum.filter(&(to_alias(&1.name) == al)) |> Enum.map(& &1.name)
        Logger.warning("Tool alias #{al} excluded: collision among #{Enum.join(names, ", ")}")
      end
    end

    Enum.filter(specs, fn spec -> Map.get(counts, to_alias(spec.name)) == 1 end)
  end

  defp platform_specs do
    [
      %{
        name: "contexla.list_instances",
        description:
          "List all configured Application Instances with their IDs. " <>
            "Call this first to get instance_id values required by other operations.",
        input_schema: %{
          "type" => "object",
          "properties" => %{},
          "required" => [],
          "additionalProperties" => false
        }
      },
      %{
        name: "contexla.list_connections",
        description:
          "List all configured Connections with their IDs, names, and connector types. " <>
            "Use to find connection IDs when configuring feeds or integrations.",
        input_schema: %{
          "type" => "object",
          "properties" => %{},
          "required" => [],
          "additionalProperties" => false
        }
      },
      %{
        name: "contexla.get_invocation",
        description: "Poll the status and result of a Tool invocation by ID.",
        input_schema: %{
          "type" => "object",
          "properties" => %{
            "invocation_id" => %{
              "type" => "string",
              "description" => "Tool invocation ID returned when a tool operation was called"
            }
          },
          "required" => ["invocation_id"],
          "additionalProperties" => false
        }
      },
      %{
        name: "contexla.get_approval",
        description:
          "Poll the status of an approval request by ID. " <>
            "Returns pending, approved (with run_id), or rejected. " <>
            "Call after receiving an approval_request_id from a requires-approval operation.",
        input_schema: %{
          "type" => "object",
          "properties" => %{
            "request_id" => %{
              "type" => "string",
              "description" => "Approval request ID returned when an operation required approval"
            }
          },
          "required" => ["request_id"],
          "additionalProperties" => false
        }
      },
      %{
        name: "contexla.get_operation_run",
        description: "Get the status and output of an Application Operation run by ID.",
        input_schema: %{
          "type" => "object",
          "properties" => %{
            "run_id" => %{
              "type" => "string",
              "description" => "Operation run ID returned when an operation was invoked"
            }
          },
          "required" => ["run_id"],
          "additionalProperties" => false
        }
      }
    ]
  end

  defp application_specs(_ctx) do
    BundleRegistry.applications()
    |> Enum.flat_map(fn definition ->
      Enum.map(definition.operations, fn op ->
        base_description = "[#{definition.name}] #{op.description || op.name}"

        description =
          if map_size(op.output_schema) > 0,
            do: "#{base_description}\nReturns: #{Jason.encode!(op.output_schema)}",
            else: base_description

        %{
          name: op.id,
          description: description,
          input_schema: with_instance_id(op.input_schema)
        }
      end)
    end)
  rescue
    _ -> []
  end

  defp tool_package_specs do
    BundleRegistry.tools()
    |> Enum.flat_map(fn definition ->
      tool_description =
        if definition.description != "", do: definition.description, else: definition.name

      Enum.map(definition.operations, fn op_name ->
        op_schema = Map.get(definition.operation_schemas, op_name, %{})
        op_description = op_schema[:description] || "#{op_name} operation"

        input_schema =
          (op_schema[:input_schema] || %{})
          |> strip_operation_field()
          |> with_instance_id()

        %{
          name: "#{definition.id}/#{op_name}",
          description: "[Tool: #{definition.name}] #{op_description}\n#{tool_description}",
          input_schema: input_schema
        }
      end)
    end)
  rescue
    _ -> []
  end

  # --- Canonical dispatch ---

  defp dispatch_canonical(%UserContext{} = ctx, name, input, opts) do
    case name do
      "contexla.list_instances" ->
        list_instances(ctx)

      "contexla.list_connections" ->
        list_connections(ctx)

      "contexla.get_invocation" ->
        get_invocation(ctx, Map.get(input, "invocation_id"))

      "contexla.get_approval" ->
        get_approval(ctx, Map.get(input, "request_id"))

      "contexla.get_operation_run" ->
        get_operation_run(ctx, Map.get(input, "run_id"))

      _ ->
        case parse_name(name) do
          {:tool, tool_id, op} -> invoke_tool_package(ctx, tool_id, op, input)
          :application_operation -> invoke_app_operation(ctx, name, input, opts)
        end
    end
  end

  defp list_instances(%UserContext{} = ctx) do
    instances = Applications.list_navigation_instances(ctx)

    text =
      if instances == [] do
        "No Application Instances configured."
      else
        Enum.map_join(instances, "\n", fn inst ->
          "id=#{inst.id}  name=#{inst.name}  application=#{inst.application_id}"
        end)
      end

    {:ok, text}
  end

  defp list_connections(%UserContext{}) do
    connections = Connections.list_connections()

    text =
      if connections == [] do
        "No Connections configured."
      else
        Enum.map_join(connections, "\n", fn c ->
          connector_meta =
            case BundleRegistry.fetch_connector(c.connector_key) do
              {:ok, def} ->
                caps = Enum.map_join(def.capabilities, ",", &to_string/1)
                " capabilities=#{caps}  connector_desc=#{def.description}"

              _ ->
                ""
            end

          desc = if c.description && c.description != "", do: "  desc=#{c.description}", else: ""
          "id=#{c.id}  name=#{c.name}  connector=#{c.connector_key}#{desc}#{connector_meta}"
        end)
      end

    {:ok, text}
  end

  defp get_invocation(_ctx, nil), do: {:error, "Missing required argument: invocation_id"}

  defp get_invocation(%UserContext{user: user}, inv_id) do
    unless valid_uuid?(inv_id) do
      {:error, "Invalid invocation_id: expected a UUID"}
    else
      case Tools.fetch_by_id(inv_id) do
        {:ok, inv} ->
          if inv.actor_user_id == user.id do
            parts = [
              "id=#{inv.id}",
              "tool_id=#{inv.tool_id}",
              "status=#{inv.status}",
              "started_at=#{inv.started_at}",
              "completed_at=#{inv.completed_at}"
            ]

            parts =
              if inv.output,
                do: parts ++ ["output=#{Jason.encode!(inv.output, pretty: true)}"],
                else: parts

            parts =
              if inv.error,
                do: parts ++ ["error_code=#{extract_invocation_error_code(inv.error)}"],
                else: parts

            {:ok, Enum.join(parts, "\n")}
          else
            {:error, "Invocation not found: #{inv_id}"}
          end

        {:error, :not_found} ->
          {:error, "Invocation not found: #{inv_id}"}
      end
    end
  end

  defp get_approval(_ctx, nil), do: {:error, "Missing required argument: request_id"}

  defp get_approval(%UserContext{} = ctx, request_id) do
    unless valid_uuid?(request_id) do
      {:error, "Invalid request_id: expected a UUID"}
    else
      case Approvals.get_request(ctx, request_id) do
        {:ok, req} ->
          parts = ["id=#{req.id}", "status=#{req.status}", "operation_id=#{req.operation_id}"]
          parts = if req.run_id, do: parts ++ ["run_id=#{req.run_id}"], else: parts
          parts = if req.resolved_at, do: parts ++ ["resolved_at=#{req.resolved_at}"], else: parts

          parts =
            if req.execution_note,
              do: parts ++ ["execution_note=#{req.execution_note}"],
              else: parts

          {:ok, Enum.join(parts, "\n")}

        {:error, :not_found} ->
          {:error, "Approval request not found: #{request_id}"}
      end
    end
  end

  defp get_operation_run(_ctx, nil), do: {:error, "Missing required argument: run_id"}

  defp get_operation_run(ctx, run_id) do
    unless valid_uuid?(run_id) do
      {:error, "Invalid run_id: expected a UUID"}
    else
      case Operations.fetch_run(ctx, run_id) do
        {:ok, run} ->
          parts = [
            "id=#{run.id}",
            "operation_id=#{run.operation_id}",
            "status=#{run.status}",
            "started_at=#{run.started_at}",
            "completed_at=#{run.completed_at}"
          ]

          parts =
            if run.output,
              do: parts ++ ["output=#{Jason.encode!(run.output, pretty: true)}"],
              else: parts

          parts =
            if run.error,
              do: parts ++ ["error_code=#{extract_invocation_error_code(run.error)}"],
              else: parts

          {:ok, Enum.join(parts, "\n")}

        {:error, :not_found} ->
          {:error, "Run not found: #{run_id}"}
      end
    end
  end

  defp invoke_app_operation(%UserContext{} = ctx, op_id, args, opts) do
    session_id = Keyword.get(opts, :session_id)
    turn_id = Keyword.get(opts, :turn_id)
    instance_id = Map.get(args, "instance_id")
    input = Map.drop(args, ["instance_id"])

    cond do
      is_nil(instance_id) ->
        {:error, "Missing required argument: instance_id"}

      not valid_uuid?(instance_id) ->
        {:error,
         "Invalid instance_id format. Call contexla__list_instances to get valid IDs, then retry with an ID from that list."}

      true ->
        result =
          Operations.invoke(ctx, instance_id, op_id, input,
            transport: :command,
            approved: false
          )

        case result do
          {:error, {:approval_required, _, version}} ->
            attrs =
              %{instance_id: instance_id, operation_id: op_id, input: input}
              |> then(fn a ->
                if session_id, do: Map.put(a, :agent_session_id, session_id), else: a
              end)
              |> then(fn a -> if turn_id, do: Map.put(a, :turn_id, turn_id), else: a end)
              |> then(fn a ->
                token_id = Keyword.get(opts, :token_id)
                if token_id, do: Map.put(a, :api_token_id, token_id), else: a
              end)

            case Approvals.create_request(ctx, attrs, version) do
              {:ok, req} ->
                {:pending_approval, req.id}

              {:error, _} ->
                {:error, "Failed to create approval request for '#{op_id}'"}
            end

          other ->
            text_from_run(other)
        end
    end
  end

  @tool_poll_interval_ms 500
  @tool_poll_timeout_ms 45_000

  defp invoke_tool_package(%UserContext{} = ctx, tool_id, operation, args) do
    case BundleRegistry.fetch_tool(tool_id) do
      {:ok, definition} ->
        instance_id = Map.get(args, "instance_id")
        input = args |> Map.drop(["instance_id"]) |> Map.put("operation", operation)

        if not valid_uuid?(instance_id) do
          {:error,
           "Missing or invalid instance_id. Call contexla__list_instances to get valid IDs, then retry with an ID from that list."}
        else
          try do
            case Services.request_tool(
                   ctx.user.id,
                   instance_id,
                   definition.id,
                   definition.version,
                   input
                 ) do
              {:ok, invocation} ->
                poll_invocation(ctx, invocation.id, deadline())

              {:error, {:version_mismatch, actual, _}} ->
                {:error, "Tool version mismatch: registry has v#{actual}"}

              {:error, reason} ->
                {:error, "Tool error: #{format_error(reason)}"}
            end
          rescue
            _e -> {:error, "Tool invocation failed"}
          end
        end

      {:error, :not_found} ->
        {:error, "Tool not found: #{tool_id}"}
    end
  end

  defp poll_invocation(%UserContext{user: user} = ctx, inv_id, deadline) do
    case Tools.fetch_by_id(inv_id) do
      {:ok, %{status: :succeeded, output: output} = inv} ->
        if inv.actor_user_id == user.id do
          {:ok, Jason.encode!(output || %{}, pretty: true)}
        else
          {:error, "Invocation not found: #{inv_id}"}
        end

      {:ok, %{status: :failed, error: error} = inv} ->
        if inv.actor_user_id == user.id do
          {:error, "Tool failed: #{extract_invocation_error_code(error)}"}
        else
          {:error, "Invocation not found: #{inv_id}"}
        end

      {:ok, %{status: status}} when status in [:timed_out, :cancelled] ->
        {:error, "Tool invocation #{status}"}

      {:ok, _pending_or_running} ->
        if System.monotonic_time(:millisecond) >= deadline do
          {:error, "Tool invocation timed out after #{div(@tool_poll_timeout_ms, 1000)}s"}
        else
          Process.sleep(@tool_poll_interval_ms)
          poll_invocation(ctx, inv_id, deadline)
        end

      {:error, :not_found} ->
        {:error, "Invocation not found: #{inv_id}"}
    end
  end

  defp deadline, do: System.monotonic_time(:millisecond) + @tool_poll_timeout_ms

  # --- Helpers ---

  def to_alias(name), do: String.replace(name, ~r/[.\/]/, "__")

  defp valid_uuid?(id) when is_binary(id),
    do: String.match?(id, ~r/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i)

  defp valid_uuid?(_), do: false

  defp text_from_run({:ok, result, invocation}) do
    {:ok, "Succeeded. invocation_id=#{invocation.id}\n#{Jason.encode!(result, pretty: true)}"}
  end

  defp text_from_run({:download, _contents, _opts, invocation}) do
    {:ok, "Download produced. invocation_id=#{invocation.id}"}
  end

  defp text_from_run({:error, reason, invocation}) do
    {:error, "Failed: #{format_error(reason)}. invocation_id=#{invocation.id}"}
  end

  defp text_from_run({:error, reason}) do
    {:error, "Operation error: #{format_error(reason)}"}
  end

  defp parse_name(name) do
    case String.split(name, "/", parts: 2) do
      [tool_id, op] when op != "" -> {:tool, tool_id, op}
      _ -> :application_operation
    end
  end

  defp with_instance_id(schema) do
    id_prop = %{
      "instance_id" => %{
        "type" => "string",
        "description" => "Application Instance ID (from contexla__list_instances)"
      }
    }

    existing_props = Map.get(schema, "properties", %{})
    existing_required = Map.get(schema, "required", [])

    Map.merge(schema, %{
      "type" => "object",
      "properties" => Map.merge(id_prop, existing_props),
      "required" => ["instance_id" | Enum.reject(existing_required, &(&1 == "instance_id"))]
    })
  end

  defp strip_operation_field(schema) do
    schema
    |> Map.update("properties", %{}, &Map.delete(&1, "operation"))
    |> Map.update("required", [], &Enum.reject(&1, fn k -> k == "operation" end))
  end

  defp format_error(:operation_not_declared), do: "operation not declared"
  defp format_error(:operation_not_executable), do: "operation not executable"
  defp format_error(:instance_not_found), do: "instance not found"
  defp format_error({:approval_required, _, _}), do: "approval required"
  defp format_error(:application_version_changed), do: "Application Instance version differs"
  defp format_error({:schema_validation_failed, _}), do: "input schema validation failed"
  defp format_error(reason) when is_atom(reason), do: to_string(reason)
  defp format_error({code, _}) when is_atom(code), do: to_string(code)
  defp format_error(_), do: "execution failed"

  defp extract_invocation_error_code(%{"code" => code}) when is_binary(code), do: code
  defp extract_invocation_error_code(_), do: "tool_execution_failed"
end
