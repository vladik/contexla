defmodule Contexla.Platform.Web.McpController do
  @moduledoc """
  MCP (Model Context Protocol) JSON-RPC 2.0 endpoint.

  Exposes Application Operations and Tool packages as discoverable tools for AI agents.
  Requires CONTEXLA_MCP_API_KEY environment variable to be set.

  Supported methods:
    tools/list  — returns all Operations and Tool operations as MCP tool definitions
    tools/call  — invokes an Operation or Tool through the platform boundary

  Tool naming conventions:
    - Application operations:        "{operation_id}"          e.g. "feeder.feed.fetch"
    - Tool package operations:       "{tool_id}/{operation}"   e.g. "com.contexla.tool.html-parser/extract"
    - Platform built-ins:            "contexla.*"              e.g. "contexla.list_instances"
  """

  use Contexla.Platform.Web, :controller

  import Ecto.Query, only: [from: 2]

  alias Contexla.Platform.{OperationRuns, Applications, ApplicationServices, Connections, Repo, ToolInvocations}
  alias Contexla.Platform.{AgentApprovalRequests}
  alias Contexla.Platform.Accounts.{ApiTokens, Scope, User}
  alias Contexla.Platform.Packages.Registry

  def handle(conn, params) do
    request_id = params["id"]

    with {:ok, scope} <- authenticate(conn),
         {:ok, method} <- validate_jsonrpc(params) do
      case dispatch(scope, method, params["params"] || %{}) do
        {:ok, result} ->
          json(conn, %{jsonrpc: "2.0", id: request_id, result: result})

        {:error, code, message} ->
          json(conn, %{
            jsonrpc: "2.0",
            id: request_id,
            error: %{code: code, message: message}
          })
      end
    else
      {:error, :unauthenticated} ->
        conn
        |> put_status(401)
        |> json(%{
          jsonrpc: "2.0",
          id: request_id,
          error: %{code: -32_001, message: "Authentication required"}
        })

      {:error, :invalid_request} ->
        json(conn, %{
          jsonrpc: "2.0",
          id: request_id,
          error: %{code: -32_600, message: "Invalid Request"}
        })
    end
  end

  defp authenticate(conn) do
    with ["Bearer " <> key] <- get_req_header(conn, "authorization") do
      authenticate_key(conn, key)
    else
      _ -> {:error, :unauthenticated}
    end
  end

  defp authenticate_key(_conn, key) do
    configured_key = Application.get_env(:contexla, :mcp_api_key)

    cond do
      not is_nil(configured_key) and Plug.Crypto.secure_compare(key, configured_key) ->
        user = Repo.one(from u in User, where: u.role == :admin, limit: 1)
        if user, do: {:ok, Scope.for_user(user)}, else: {:error, :unauthenticated}

      String.starts_with?(key, "ctx_") ->
        case ApiTokens.verify(key) do
          {:ok, user} -> {:ok, Scope.for_user(user)}
          {:error, _} -> {:error, :unauthenticated}
        end

      true ->
        {:error, :unauthenticated}
    end
  end

  defp validate_jsonrpc(%{"jsonrpc" => "2.0", "method" => method}) when is_binary(method),
    do: {:ok, method}

  defp validate_jsonrpc(_), do: {:error, :invalid_request}

  defp dispatch(_scope, "tools/list", _params) do
    tools = platform_tools() ++ application_tools() ++ tool_package_tools()
    {:ok, %{tools: tools}}
  end

  defp dispatch(scope, "tools/call", %{"name" => "contexla.list_instances"}) do
    instances = Applications.list_navigation_instances(scope)

    text =
      if instances == [] do
        "No Application Instances configured."
      else
        Enum.map_join(instances, "\n", fn inst ->
          "id=#{inst.id}  name=#{inst.name}  application=#{inst.application_id}"
        end)
      end

    {:ok, %{content: [%{type: "text", text: text}], isError: false}}
  end

  defp dispatch(_scope, "tools/call", %{"name" => "contexla.list_connections"}) do
    connections = Connections.list_connections()

    text =
      if connections == [] do
        "No Connections configured."
      else
        Enum.map_join(connections, "\n", fn c ->
          connector_meta =
            case Registry.fetch_connector(c.connector_key) do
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

    {:ok, %{content: [%{type: "text", text: text}], isError: false}}
  end

  defp dispatch(_scope, "tools/call", %{
         "name" => "contexla.get_invocation",
         "arguments" => args
       }) do
    case Map.get(args, "invocation_id") do
      nil ->
        {:error, -32_602, "Missing required argument: invocation_id"}

      inv_id ->
        case ToolInvocations.fetch_by_id(inv_id) do
          {:ok, inv} ->
            parts = [
              "id=#{inv.id}",
              "tool_id=#{inv.tool_id}",
              "status=#{inv.status}",
              "started_at=#{inv.started_at}",
              "completed_at=#{inv.completed_at}"
            ]

            parts = if inv.output, do: parts ++ ["output=#{Jason.encode!(inv.output, pretty: true)}"], else: parts
            parts = if inv.error, do: parts ++ ["error=#{Jason.encode!(inv.error)}"], else: parts

            {:ok, %{content: [%{type: "text", text: Enum.join(parts, "\n")}], isError: false}}

          {:error, :not_found} ->
            {:error, -32_602, "Invocation not found: #{inv_id}"}
        end
    end
  end

  defp dispatch(_scope, "tools/call", %{
         "name" => "contexla.get_approval",
         "arguments" => args
       }) do
    case Map.get(args, "request_id") do
      nil ->
        {:error, -32_602, "Missing required argument: request_id"}

      request_id ->
        case AgentApprovalRequests.get_request(request_id) do
          {:ok, req} ->
            parts = ["id=#{req.id}", "status=#{req.status}", "operation_id=#{req.operation_id}"]

            parts =
              if req.run_id,
                do: parts ++ ["run_id=#{req.run_id}"],
                else: parts

            parts =
              if req.resolved_at,
                do: parts ++ ["resolved_at=#{req.resolved_at}"],
                else: parts

            {:ok, %{content: [%{type: "text", text: Enum.join(parts, "\n")}], isError: false}}

          {:error, :not_found} ->
            {:error, -32_602, "Approval request not found: #{request_id}"}
        end
    end
  end

  defp dispatch(scope, "tools/call", %{
         "name" => "contexla.get_operation_run",
         "arguments" => args
       }) do
    case Map.get(args, "run_id") do
      nil ->
        {:error, -32_602, "Missing required argument: run_id"}

      run_id ->
        case OperationRuns.fetch_run(scope, run_id) do
          {:ok, run} ->
            parts = [
              "id=#{run.id}",
              "operation_id=#{run.operation_id}",
              "status=#{run.status}",
              "started_at=#{run.started_at}",
              "completed_at=#{run.completed_at}"
            ]

            parts = if run.output, do: parts ++ ["output=#{Jason.encode!(run.output, pretty: true)}"], else: parts
            parts = if run.error, do: parts ++ ["error=#{Jason.encode!(run.error)}"], else: parts

            {:ok, %{content: [%{type: "text", text: Enum.join(parts, "\n")}], isError: false}}

          {:error, :not_found} ->
            {:error, -32_602, "Run not found: #{run_id}"}
        end
    end
  end

  defp dispatch(scope, "tools/call", %{"name" => name, "arguments" => args})
       when is_binary(name) do
    case parse_tool_call(name) do
      {:tool, tool_id, operation} ->
        case Registry.fetch_tool(tool_id) do
          {:ok, definition} ->
            invoke_tool_package(scope, definition, Map.put(args, "operation", operation))

          {:error, :not_found} ->
            {:error, -32_601, "Tool not found: #{tool_id}"}
        end

      :application_operation ->
        invoke_application_operation(scope, name, args)
    end
  end

  defp dispatch(_scope, "tools/call", _params) do
    {:error, -32_602, "Invalid params: name and arguments are required"}
  end

  defp dispatch(_scope, method, _params) do
    {:error, -32_601, "Method not found: #{method}"}
  end

  defp parse_tool_call(name) do
    case String.split(name, "/", parts: 2) do
      [tool_id, operation] when operation != "" -> {:tool, tool_id, operation}
      _ -> :application_operation
    end
  end

  defp invoke_application_operation(scope, op_id, args) do
    instance_id = Map.get(args, "instance_id")
    input = Map.drop(args, ["instance_id"])

    if is_nil(instance_id) do
      {:error, -32_602, "Missing required argument: instance_id"}
    else
      result =
        OperationRuns.invoke(scope, instance_id, op_id, input,
          transport: :command,
          approved: false
        )

      case result do
        {:error, {:approval_required, _}} ->
          case AgentApprovalRequests.create_request(%{
                 requested_by_user_id: scope.user.id,
                 instance_id: instance_id,
                 operation_id: op_id,
                 input: input
               }) do
            {:ok, req} ->
              text =
                "Operation '#{op_id}' requires human approval.\n" <>
                  "approval_request_id=#{req.id}\n" <>
                  "A human must approve this in the Contexla approval queue.\n" <>
                  "Call contexla.get_approval with this request_id to check the decision."

              {:ok, %{content: [%{type: "text", text: text}], isError: false}}

            {:error, _} ->
              {:error, -32_603, "Failed to create approval request for '#{op_id}'"}
          end

        other ->
          mcp_result_from_invocation(other)
      end
    end
  end

  defp invoke_tool_package(scope, definition, args) do
    instance_id = Map.get(args, "instance_id")
    input = Map.drop(args, ["instance_id"])

    if is_nil(instance_id) do
      {:error, -32_602, "Missing required argument: instance_id"}
    else
      case ApplicationServices.request_tool(
             scope.user.id,
             instance_id,
             definition.id,
             definition.version,
             input
           ) do
        {:ok, invocation} ->
          text =
            "Tool invocation queued.\ninvocation_id=#{invocation.id}\nstatus=#{invocation.status}"

          {:ok, %{content: [%{type: "text", text: text}], isError: false}}

        {:error, {:version_mismatch, actual, _requested}} ->
          {:error, -32_603, "Tool version mismatch: registry has v#{actual}"}

        {:error, reason} ->
          {:error, -32_603, "Tool error: #{format_error(reason)}"}
      end
    end
  end

  defp mcp_result_from_invocation({:ok, result, invocation}) do
    text = "Succeeded. invocation_id=#{invocation.id}\n#{Jason.encode!(result, pretty: true)}"
    {:ok, %{content: [%{type: "text", text: text}], isError: false}}
  end

  defp mcp_result_from_invocation({:download, _contents, _opts, invocation}) do
    text = "Download produced. invocation_id=#{invocation.id}"
    {:ok, %{content: [%{type: "text", text: text}], isError: false}}
  end

  defp mcp_result_from_invocation({:error, reason, invocation}) do
    text = "Failed: #{format_error(reason)}. invocation_id=#{invocation.id}"
    {:ok, %{content: [%{type: "text", text: text}], isError: true}}
  end

  defp mcp_result_from_invocation({:error, reason}) do
    {:error, -32_603, "Operation error: #{format_error(reason)}"}
  end

  defp format_error(:operation_not_declared), do: "operation not declared"
  defp format_error(:operation_not_executable), do: "operation not executable"
  defp format_error(:instance_not_found), do: "instance not found"
  defp format_error({:approval_required, _}), do: "approval required"
  defp format_error({:schema_validation_failed, _}), do: "input schema validation failed"
  defp format_error(reason) when is_atom(reason), do: to_string(reason)
  defp format_error(reason), do: inspect(reason)

  defp platform_tools do
    [
      %{
        name: "contexla.list_instances",
        description:
          "List all configured Application Instances with their IDs. " <>
            "Call this first to get instance_id values required by other operations.",
        inputSchema: %{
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
        inputSchema: %{
          "type" => "object",
          "properties" => %{},
          "required" => [],
          "additionalProperties" => false
        }
      },
      %{
        name: "contexla.get_invocation",
        description:
          "Poll the status and result of a Tool invocation by ID. " <>
            "Call after a tool operation to check whether it completed and retrieve its output.",
        inputSchema: %{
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
        inputSchema: %{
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
        inputSchema: %{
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

  defp application_tools do
    Registry.applications()
    |> Enum.flat_map(fn definition ->
      Enum.map(definition.operations, fn op ->
        base_description = "[#{definition.name}] #{op.description || op.name}"

        description =
          if map_size(op.output_schema) > 0 do
            "#{base_description}\nReturns: #{Jason.encode!(op.output_schema)}"
          else
            base_description
          end

        %{
          name: op.id,
          description: description,
          inputSchema: with_instance_id(op.input_schema)
        }
      end)
    end)
  rescue
    _ -> []
  end

  defp tool_package_tools do
    Registry.tools()
    |> Enum.flat_map(fn definition ->
      manifest = definition.entry_module.__manifest__()
      op_schemas = Map.get(manifest, "operationSchemas", %{})
      tool_description = Map.get(manifest, "description", definition.name)

      Enum.map(definition.operations, fn op_name ->
        op_schema = Map.get(op_schemas, op_name, %{})
        op_description = Map.get(op_schema, "description", "#{op_name} operation")

        input_schema =
          op_schema
          |> Map.get("inputSchema", %{})
          |> strip_operation_field()

        %{
          name: "#{definition.id}/#{op_name}",
          description: "[Tool: #{definition.name}] #{op_description}\n#{tool_description}",
          inputSchema: with_instance_id(input_schema)
        }
      end)
    end)
  rescue
    _ -> []
  end

  defp strip_operation_field(schema) do
    schema
    |> Map.update("properties", %{}, &Map.delete(&1, "operation"))
    |> Map.update("required", [], &Enum.reject(&1, fn k -> k == "operation" end))
  end

  defp with_instance_id(schema) do
    id_prop = %{
      "instance_id" => %{
        "type" => "string",
        "description" => "Application Instance ID (from contexla.list_instances)"
      }
    }

    existing_props = Map.get(schema, "properties", %{})
    existing_required = Map.get(schema, "required", [])

    Map.merge(schema, %{
      "properties" => Map.merge(id_prop, existing_props),
      "required" => ["instance_id" | Enum.reject(existing_required, &(&1 == "instance_id"))]
    })
  end
end
