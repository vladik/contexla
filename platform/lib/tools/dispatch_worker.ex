defmodule Contexla.Platform.Tools.DispatchWorker do
  @moduledoc """
  Worker that executes a registered tool on behalf of a requesting application.

  Jobs are inserted into the tool's configured queue so concurrency limits in
  `tool.json` are respected. The worker fetches the tool's entry module from
  the registry at runtime — no compile-time dependency on any tool package.
  """

  use Contexla.Platform.Background.Worker, queue: :default, max_attempts: 3

  alias Contexla.Platform.BundleRegistry
  alias Contexla.Platform.Tools

  @impl true
  def perform(%Job{
        args: %{"invocation_id" => inv_id, "tool_id" => tool_id},
        attempt: attempt,
        max_attempts: max_attempts
      }) do
    with {:ok, inv} <- Tools.fetch_by_id(inv_id),
         {:ok, definition} <- BundleRegistry.fetch_tool(tool_id),
         {:ok, inv} <- Tools.mark_running(inv) do
      result =
        try do
          case definition.entry_module.execute(inv.input, []) do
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
end
