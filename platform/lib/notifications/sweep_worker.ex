defmodule Contexla.Platform.Notifications.SweepWorker do
  use Contexla.Platform.Execution.Worker, queue: :default, max_attempts: 1

  import Ecto.Query

  alias Contexla.Platform.Delivery.Attempt

  alias Contexla.Platform.Repo

  alias Contexla.Platform.Notifications.{
    ConditionState,
    Configuration,
    Decisions,
    Dispatch,
    Event
  }

  @impl true
  def perform(%Job{}) do
    now = Configuration.database_now()

    pending =
      Repo.all(
        from e in Event,
          where: e.status == :pending,
          order_by: [e.accepted_at, e.id],
          limit: 100,
          select: e.id
      )

    due =
      Repo.all(
        from s in ConditionState,
          where: s.status == :active and s.due_at <= ^now,
          order_by: [s.due_at, s.id],
          limit: 100,
          select: s.id
      )

    late =
      Repo.all(
        from a in Attempt,
          where: a.reason == "pending_opening_reconciliation",
          order_by: [a.finished_at, a.id],
          limit: 100,
          select: a.id
      )

    results =
      Enum.map(pending, &Decisions.process(&1, now)) ++
        Enum.map(due, &Decisions.due(&1, now)) ++
        Enum.map(late, &Dispatch.reconcile_opening(&1, now))

    if Enum.any?(results, &match?({:error, _}, &1)),
      do: {:error, :notification_sweep_incomplete},
      else: :ok
  end
end
