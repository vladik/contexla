defmodule Contexla.Platform.Intelligence.Runner do
  @moduledoc """
  Unified execution layer for all AI surfaces.

  Every surface — inline explain components, the agent chat page, background agents —
  calls this module. The agentic loop (tool_use → dispatch → tool_result → continue)
  is implemented once here.
  """

  require Logger

  alias Contexla.Platform.{Secrets}
  alias Contexla.Platform.Intelligence
  alias Contexla.Platform.Intelligence.{ContextAssembler, Tools}

  @default_max_turns 10

  @doc """
  Runs an AI task and returns the final text response.

  Options:
  - `ctx:`        %UserContext{}                       Required for tool dispatch and context assembly
  - `tools:`        :all | :none | [tool_name]     Tools to expose; default :none
  - `context:`      %{instance: ..., page: ...}    Extra context hints for the system prompt
  - `system:`       String.t()                     Override the assembled system prompt entirely
  - `model:`        String.t()                     Model to use; defaults to provider default
  - `max_turns:`    integer                        Agentic loop limit; default 10
  - `on_tool_call:` (name, input -> any)           Callback fired before each tool dispatch
  - `session_id:`   String.t()                     Agent session ID stored for approval correlation
  """
  @spec run([map()], keyword()) ::
          {:ok, String.t()} | {:error, term()} | {:pending_approval, String.t()}
  def run(messages, opts \\ []) do
    provider =
      case Keyword.get(opts, :provider_key) do
        nil ->
          Intelligence.default_provider()

        key ->
          case Intelligence.fetch_provider(key) do
            {:ok, p} -> p
            _ -> nil
          end
      end

    if is_nil(provider) do
      {:error, :no_provider}
    else
      ctx = Keyword.get(opts, :ctx)
      model = Keyword.get(opts, :model, List.first(provider.models))
      max_turns = Keyword.get(opts, :max_turns, @default_max_turns)
      on_tool_call = Keyword.get(opts, :on_tool_call)
      system = build_system(ctx, opts)
      tool_specs = build_tool_specs(ctx, Keyword.get(opts, :tools, :none))

      meta = %{
        session_id: Keyword.get(opts, :session_id),
        turn_id: Keyword.get(opts, :turn_id)
      }

      case resolve_credential_opts(provider) do
        {:ok, cred_opts} ->
          loop(
            messages,
            provider,
            system,
            tool_specs,
            model,
            ctx,
            max_turns,
            on_tool_call,
            cred_opts,
            meta
          )

        {:error, _} = err ->
          err
      end
    end
  end

  # --- Loop ---

  defp loop(
         _messages,
         _provider,
         _system,
         _tool_specs,
         _model,
         _scope,
         0,
         _on_tool_call,
         _cred_opts,
         _meta
       ) do
    {:error, :max_turns}
  end

  defp loop(
         messages,
         provider,
         system,
         tool_specs,
         model,
         ctx,
         turns_left,
         on_tool_call,
         cred_opts,
         meta
       ) do
    call_opts =
      [model: model, system: system]
      |> Keyword.merge(cred_opts)
      |> then(fn opts ->
        if tool_specs != [], do: Keyword.put(opts, :tool_specs, tool_specs), else: opts
      end)

    case provider.module.complete(messages, call_opts) do
      {:ok, completion} ->
        handle_completion(
          completion,
          messages,
          provider,
          system,
          tool_specs,
          model,
          ctx,
          turns_left - 1,
          on_tool_call,
          cred_opts,
          meta
        )

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp handle_completion(
         %{stop_reason: :tool_use, content: blocks},
         messages,
         provider,
         system,
         tool_specs,
         model,
         ctx,
         turns_left,
         on_tool_call,
         cred_opts,
         meta
       )
       when is_list(blocks) do
    tool_use_blocks = Enum.filter(blocks, &(block_type(&1) == "tool_use"))

    assistant_msg = %{role: :assistant, content: blocks}

    allowed_names = MapSet.new(tool_specs, & &1.name)

    # Process tool calls one at a time. Stop immediately if any requires approval —
    # the loop does not continue and no further tool calls are dispatched.
    dispatch_result =
      Enum.reduce_while(tool_use_blocks, {:ok, []}, fn block, {:ok, acc} ->
        id = block[:id] || block["id"]
        name = block[:name] || block["name"]
        input = block[:input] || block["input"] || %{}

        if is_function(on_tool_call, 2), do: on_tool_call.(name, input)

        outcome =
          cond do
            not is_map(input) ->
              Logger.warning("tool call rejected: input is not a map", tool: name)
              {:ok, "Error: tool input must be an object"}

            tool_specs == [] ->
              Logger.warning("tool call rejected: no tools were advertised for this request",
                tool: name
              )

              {:ok, "Error: tool calls are not enabled for this request"}

            not MapSet.member?(allowed_names, name) ->
              Logger.warning("tool call rejected: not in allowed set", tool: name)
              {:ok, "Error: tool '#{name}' is not available"}

            is_nil(ctx) ->
              {:ok, "Error: tool calls require a ctx"}

            true ->
              case Tools.dispatch(ctx, name, input,
                     session_id: meta.session_id,
                     turn_id: meta.turn_id
                   ) do
                {:ok, text} ->
                  {:ok, text}

                {:pending_approval, request_id} ->
                  {:pending_approval, request_id}

                {:error, _} ->
                  Logger.warning("tool dispatch failed", tool: name)
                  {:ok, "Error: tool execution failed"}
              end
          end

        case outcome do
          {:pending_approval, request_id} ->
            {:halt, {:pending_approval, request_id}}

          {:ok, result_text} ->
            tool_result = %{type: :tool_result, tool_use_id: id, content: result_text}
            {:cont, {:ok, acc ++ [tool_result]}}
        end
      end)

    case dispatch_result do
      {:pending_approval, request_id} ->
        {:pending_approval, request_id}

      {:ok, tool_results} ->
        user_msg = %{role: :user, content: tool_results}
        new_messages = messages ++ [assistant_msg, user_msg]

        loop(
          new_messages,
          provider,
          system,
          tool_specs,
          model,
          ctx,
          turns_left,
          on_tool_call,
          cred_opts,
          meta
        )
    end
  end

  defp handle_completion(
         %{content: content},
         _messages,
         _provider,
         _system,
         _tool_specs,
         _model,
         _scope,
         _turns_left,
         _on_tool_call,
         _cred_opts,
         _meta
       ) do
    {:ok, extract_text(content)}
  end

  # --- Credentials ---

  # Resolves managed provider credentials from Secrets if assigned.
  # :not_found → no managed key assigned; env-key fallback allowed in provider.
  # :disabled/:expired → hard error; assigned but invalid key must NOT trigger fallback.
  # Payload missing api_key field → hard error; prevents nil from silently triggering env fallback.
  defp resolve_credential_opts(provider) do
    case Secrets.resolve_for_use("intelligence_provider", provider.key, "api_key") do
      {:ok, %{"api_key" => key}, _} when is_binary(key) and key != "" ->
        {:ok, [api_key: key]}

      {:ok, _, _} ->
        {:error, {:credential_resolution_failed, :missing_api_key_field}}

      {:error, :not_found} ->
        {:ok, []}

      {:error, reason} ->
        {:error, {:credential_resolution_failed, reason}}
    end
  end

  # --- Helpers ---

  defp build_system(ctx, opts) do
    cond do
      system = Keyword.get(opts, :system) ->
        system

      ctx ->
        context = Keyword.get(opts, :context, %{})
        ContextAssembler.build(ctx, instance: Map.get(context, :instance))

      true ->
        ""
    end
  end

  defp build_tool_specs(_scope, :none), do: []
  defp build_tool_specs(ctx, :all) when not is_nil(ctx), do: Tools.specs(ctx)

  defp build_tool_specs(ctx, names) when is_list(names) and not is_nil(ctx) do
    ctx |> Tools.specs() |> Enum.filter(&Enum.member?(names, &1.name))
  end

  defp build_tool_specs(_scope, _), do: []

  defp extract_text(text) when is_binary(text), do: text

  defp extract_text(blocks) when is_list(blocks) do
    blocks
    |> Enum.filter(&(block_type(&1) == "text"))
    |> Enum.map_join("\n", fn b -> b[:text] || b["text"] || "" end)
  end

  defp extract_text(_), do: ""

  defp block_type(%{type: type}) when is_atom(type), do: Atom.to_string(type)
  defp block_type(%{"type" => type}) when is_binary(type), do: type
  defp block_type(_), do: ""
end
