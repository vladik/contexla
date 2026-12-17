defmodule Contexla.Platform.ToolInvocations.ToolDispatchWorker do
  @moduledoc """
  Oban worker that executes a registered tool on behalf of a requesting application.

  Jobs are inserted into the tool's configured queue so concurrency limits in
  `tool.json` are respected. The worker fetches the tool's entry module from
  the registry at runtime — no compile-time dependency on any tool package.
  """

  use Contexla.Platform.Background.Worker, queue: :default, max_attempts: 3

  alias Contexla.Platform.Packages.Registry
  alias Contexla.Platform.ToolInvocations

  @impl Oban.Worker
  def perform(%Oban.Job{
        args: %{"invocation_id" => inv_id, "tool_id" => tool_id},
        attempt: attempt,
        max_attempts: max_attempts
      }) do
    with {:ok, inv} <- ToolInvocations.fetch_by_id(inv_id),
         {:ok, definition} <- Registry.fetch_tool(tool_id) do
      ToolInvocations.mark_running(inv_id)

      result =
        try do
          definition.entry_module.execute(inv.input, [])
        rescue
          e -> {:error, {:tool_exception, Exception.message(e)}}
        catch
          kind, reason -> {:error, {kind, reason}}
        end

      case {result, attempt >= max_attempts} do
        {{:ok, _} = ok, _} ->
          ToolInvocations.complete(inv_id, ok)
          :ok

        {{:error, _} = error, true} ->
          ToolInvocations.complete(inv_id, error)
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
