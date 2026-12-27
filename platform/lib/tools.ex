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
    Invocations.mark_completed_if_running(id,
      status: :succeeded,
      output: output,
      execution_status: :completed
    )
  end

  def complete(id, {:error, reason}) do
    Invocations.mark_completed_if_running(id,
      status: :failed,
      error: %{"reason" => inspect(reason)},
      execution_status: execution_status_for(reason)
    )
  end

  @doc """
  Resets a running invocation back to pending before Oban retries the DispatchWorker job.
  Idempotent — no-op if the sweeper already finalized the invocation.
  """
  def reset_for_retry(id), do: Invocations.reset_to_pending(id)

  @doc "Expires all pending invocations past their queue_timeout_seconds."
  def expire_timed_out, do: Invocations.expire_timed_out()

  @doc "Marks running invocations stuck for longer than `threshold_seconds` (default 1800) as failed. Recovers from unexpected worker node crashes."
  def expire_abandoned(threshold_seconds \\ 1800),
    do: Invocations.expire_abandoned(threshold_seconds)

  defp execution_status_for({:exit, :timeout}), do: :target_timeout
  defp execution_status_for(%{"reason" => "credential_resolution_failed"}), do: :credential_error
  defp execution_status_for(_), do: :worker_crashed
end
