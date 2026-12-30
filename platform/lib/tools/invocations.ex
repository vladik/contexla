defmodule Contexla.Platform.Tools.Invocations do
  @moduledoc "Persistence layer for Tool invocation records."

  import Ecto.Query

  alias Contexla.Platform.Tools.Invocation
  alias Contexla.Platform.Repo

  def insert(attrs) do
    %Invocation{}
    |> Invocation.create_changeset(attrs)
    |> Repo.insert()
  end

  def get_by_id(id) do
    case Repo.get(Invocation, id) do
      nil -> {:error, :not_found}
      inv -> {:ok, inv}
    end
  end

  def update(inv, status, extra \\ %{}) do
    inv
    |> Invocation.status_changeset(status, extra)
    |> Repo.update()
  end

  @doc """
  Atomically transitions a pending invocation to running, recording the worker
  node and location tag. Returns `{:error, :not_pending}` if the row was already
  claimed or expired by the QueueTimeoutSweeper — the caller should discard the
  Oban job in that case.
  """
  def mark_running_if_pending(inv, opts \\ []) do
    now = DateTime.utc_now(:second)

    {count, _} =
      from(i in Invocation,
        where:
          i.id == ^inv.id and
            i.status == :pending and
            (is_nil(i.queue_timeout_seconds) or
               i.inserted_at >=
                 fragment("?::timestamp - ? * INTERVAL '1 second'", ^now, i.queue_timeout_seconds))
      )
      |> Repo.update_all(
        set: [
          status: :running,
          started_at: now,
          worker_node: opts[:worker_node],
          location_tag: opts[:location_tag]
        ]
      )

    if count == 1 do
      {:ok,
       %{
         inv
         | status: :running,
           started_at: now,
           worker_node: opts[:worker_node],
           location_tag: opts[:location_tag]
       }}
    else
      {:error, :not_pending}
    end
  end

  @doc """
  Atomically transitions a running invocation to its final state.

  Returns `{:ok, :completed}` when the row was updated, or `{:ok, :already_resolved}`
  when the QueueTimeoutSweeper (or a concurrent completion) already finalized it.
  `fields` is a keyword list of column → value pairs; `completed_at` is set automatically.
  """
  def mark_completed_if_running(id, fields) when is_list(fields) do
    now = DateTime.utc_now(:second)
    set = Keyword.put_new(fields, :completed_at, now)

    {count, _} =
      from(i in Invocation, where: i.id == ^id and i.status == :running)
      |> Repo.update_all(set: set)

    if count == 1, do: {:ok, :completed}, else: {:ok, :already_resolved}
  end

  @doc """
  Resets a running invocation back to pending so Oban can retry the DispatchWorker job.

  Called before the worker returns a retryable error. No-op when the QueueTimeoutSweeper
  or a concurrent completion has already finalized the invocation.
  """
  def reset_to_pending(id) do
    from(i in Invocation, where: i.id == ^id and i.status == :running)
    |> Repo.update_all(
      set: [status: :pending, started_at: nil, worker_node: nil, location_tag: nil]
    )

    :ok
  end

  @doc """
  Marks running invocations that have been executing for longer than
  `threshold_seconds` as failed with execution_status `:worker_crashed`.

  Handles the case where a worker node terminated unexpectedly mid-execution,
  leaving the invocation stuck in :running. Safe to run concurrently — the
  conditional WHERE on `status = :running` ensures each row is updated at most once.

  Returns the number of invocations expired.
  """
  def expire_abandoned(threshold_seconds \\ 1800) do
    now = DateTime.utc_now(:second)
    cutoff = DateTime.add(now, -threshold_seconds, :second)

    {count, _} =
      from(i in Invocation,
        where: i.status == :running and i.started_at < ^cutoff
      )
      |> Repo.update_all(
        set: [
          status: :failed,
          execution_status: :worker_crashed,
          completed_at: now,
          error: %{"reason" => "abandoned_execution"}
        ]
      )

    count
  end

  @doc """
  Marks all pending invocations past their `queue_timeout_seconds` as failed
  with execution_status `:queue_timeout`. Safe to run concurrently on multiple
  nodes — the conditional WHERE ensures each row is updated at most once.

  Returns the number of invocations expired.
  """
  def expire_timed_out do
    now = DateTime.utc_now(:second)

    {count, _} =
      from(i in Invocation,
        where:
          i.status == :pending and
            not is_nil(i.queue_timeout_seconds) and
            i.inserted_at <
              fragment("?::timestamp - ? * INTERVAL '1 second'", ^now, i.queue_timeout_seconds)
      )
      |> Repo.update_all(
        set: [
          status: :failed,
          execution_status: :queue_timeout,
          completed_at: now,
          error: %{"reason" => "queue_timeout"}
        ]
      )

    count
  end
end
