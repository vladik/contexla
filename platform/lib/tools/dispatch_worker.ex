defmodule Contexla.Platform.Tools.DispatchWorker do
  @moduledoc """
  Worker that executes a registered tool on behalf of a requesting application.

  Jobs are inserted into the tool's configured queue so concurrency limits in
  `tool.json` are respected. The worker fetches the tool's entry module from
  the registry at runtime — no compile-time dependency on any tool package.

  Before calling execute, the worker resolves all "$secret:<uuid>" credential
  references found anywhere in the invocation input. Resolved values exist only
  in memory for the duration of the execute call and are never persisted.
  """

  use Contexla.Platform.Execution.Worker, queue: :default, max_attempts: 3

  require Logger

  alias Contexla.Platform.{BundleRegistry, Credentials, Tools}

  @impl true
  def perform(%Job{
        args: %{"invocation_id" => inv_id, "tool_id" => tool_id},
        attempt: attempt,
        max_attempts: max_attempts
      }) do
    with {:ok, inv} <- Tools.fetch_by_id(inv_id),
         {:ok, definition} <- BundleRegistry.fetch_tool(tool_id),
         {:ok, inv} <- Tools.mark_running(inv) do
      execution_input = resolve_credential_refs(inv.input)

      result =
        try do
          case definition.entry_module.execute(execution_input, []) do
            {:ok, output} when is_map(output) -> {:ok, output}
            {:ok, _} -> {:error, :invalid_tool_result}
            {:error, _} = error -> error
            other -> {:error, {:unexpected_result, other}}
          end
        rescue
          e -> {:error, {:tool_exception, Exception.message(e)}}
        catch
          kind, reason -> {:error, {kind, reason}}
        end

      case {result, attempt >= max_attempts} do
        {{:ok, _} = ok, _} ->
          Tools.complete(inv_id, ok)
          :ok

        {{:error, _} = error, true} ->
          Tools.complete(inv_id, error)
          error

        {{:error, _} = error, false} ->
          error
      end
    else
      {:error, :not_found} -> {:error, :invocation_not_found}
      error -> error
    end
  end

  # Recursively walks the input and resolves any "$secret:<uuid>" string to its
  # actual value. Works for maps, lists, and scalar strings. Unresolvable refs
  # are left as-is so the tool receives the ref string and fails explicitly —
  # the error surfaces in the invocation result rather than silently continuing.
  defp resolve_credential_refs(value) when is_map(value) do
    Map.new(value, fn {k, v} -> {k, resolve_credential_refs(v)} end)
  end

  defp resolve_credential_refs(value) when is_list(value) do
    Enum.map(value, &resolve_credential_refs/1)
  end

  defp resolve_credential_refs(value) when is_binary(value) do
    if Credentials.ref?(value) do
      case Credentials.resolve(value) do
        {:ok, actual} ->
          actual

        {:error, reason} ->
          Logger.warning("DispatchWorker: unresolvable credential ref #{inspect(value)}: #{reason}")
          value
      end
    else
      value
    end
  end

  defp resolve_credential_refs(value), do: value
end
