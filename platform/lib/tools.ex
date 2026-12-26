defmodule Contexla.Platform.Tools do
  @moduledoc """
  Public facade for tool invocation lifecycle management.

  Tools are registered packages that execute discrete tasks on behalf of
  Application Instances. Each invocation is tracked through its lifecycle:
  pending → running → succeeded | failed.
  """

  alias Contexla.Platform.Tools.{Invocation, Invocations}

  def create(attrs), do: Invocations.insert(attrs)

  def fetch_by_id(id), do: Invocations.get_by_id(id)

  @doc """
  Atomically transitions a pending invocation to running. Accepts `:worker_node`
  and `:location_tag` options which are recorded on the invocation row.

  Returns `{:error, :not_pending}` if the invocation was already claimed or
  expired — DispatchWorker should discard the Oban job in that case.
  """
  def mark_running(%Invocation{} = inv, opts \\ []) do
    Invocations.mark_running_if_pending(inv,
      worker_node: opts[:worker_node],
      location_tag: opts[:location_tag]
    )
  end

  def complete(id, {:ok, output}) when is_map(output) do
    with {:ok, inv} <- Invocations.get_by_id(id) do
      Invocations.update(inv, :succeeded, %{
        output: output,
        completed_at: DateTime.utc_now(:second),
        execution_status: :completed
      })
    end
  end

  def complete(id, {:error, reason}) do
    with {:ok, inv} <- Invocations.get_by_id(id) do
      Invocations.update(inv, :failed, %{
        error: %{"reason" => inspect(reason)},
        completed_at: DateTime.utc_now(:second),
        execution_status: execution_status_for(reason)
      })
    end
  end

  @doc "Expires all pending invocations past their queue_timeout_seconds."
  def expire_timed_out, do: Invocations.expire_timed_out()

  defp execution_status_for({:exit, :timeout}), do: :target_timeout
  defp execution_status_for(%{"reason" => "credential_resolution_failed"}), do: :credential_error
  defp execution_status_for(_), do: :worker_crashed
end
