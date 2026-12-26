defmodule Contexla.Platform.Tools.DispatchWorker do
  @moduledoc """
  Worker that executes a registered tool on behalf of a requesting application.

  Jobs are inserted into the tool's configured queue so concurrency limits in
  `tool.json` are respected. The worker fetches the tool's entry module from
  the registry at runtime — no compile-time dependency on any tool package.
  """

  use Contexla.Platform.Execution.Worker, queue: :default, max_attempts: 3

  alias Contexla.Platform.BundleRegistry
  alias Contexla.Platform.Tools

  @impl true
  def perform(%Job{
        args: %{"invocation_id" => inv_id, "tool_id" => tool_id} = args,
        attempt: attempt,
        max_attempts: max_attempts
      }) do
    runtime_credentials = Map.get(args, "runtime_credentials") || %{}

    with {:ok, inv} <- Tools.fetch_by_id(inv_id),
         {:ok, definition} <- BundleRegistry.fetch_tool(tool_id),
         {:ok, inv} <- Tools.mark_running(inv) do
      execution_input = deep_merge(inv.input, runtime_credentials)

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

  defp deep_merge(base, overlay) when is_map(base) and is_map(overlay) do
    Map.merge(base, overlay, fn _k, v1, v2 ->
      if is_map(v1) and is_map(v2), do: deep_merge(v1, v2), else: v2
    end)
  end

  defp deep_merge(_base, overlay), do: overlay
end
