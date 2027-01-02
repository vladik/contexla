defmodule Contexla.Platform.Notifications.SweepWorker do
  use Contexla.Platform.Execution.Worker, queue: :default, max_attempts: 1

  import Ecto.Query

  alias Contexla.Platform.Repo

  alias Contexla.Platform.Notifications.{
    ConditionState,
    Configuration,
    Decisions,
    Delivery,
    DeliveryAttempt,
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

    running_since = DateTime.add(now, -60, :second)

    repair =
      Repo.all(
        from d in Delivery,
          as: :delivery,
          where:
            (d.status == :processing and d.claim_expires_at <= ^now) or
              (d.status in [:pending, :retrying] and
                 (is_nil(d.next_attempt_at) or d.next_attempt_at <= ^now) and
                 not exists(
                   from j in Oban.Job,
                     where:
                       j.worker == "Contexla.Platform.Notifications.SendWorker" and
                         (j.state in ["available", "scheduled", "retryable"] or
                            (j.state == "executing" and j.attempted_at > ^running_since)) and
                         fragment(
                           "?->>'delivery_id' = ?::text AND ?->>'cycle' = ?::text",
                           j.args,
                           parent_as(:delivery).id,
                           j.args,
                           parent_as(:delivery).cycle
                         )
                 )),
          order_by: [asc_nulls_first: d.next_attempt_at, asc: d.id],
          limit: 100,
          select: d.id
      )

    late =
      Repo.all(
        from a in DeliveryAttempt,
          where: a.reason == "pending_opening_reconciliation",
          order_by: [a.finished_at, a.id],
          limit: 100,
          select: a.id
      )

    results =
      Enum.map(pending, &Decisions.process(&1, now)) ++
        Enum.map(due, &Decisions.due(&1, now)) ++
        Enum.map(repair, &Dispatch.recover(&1, now)) ++
        Enum.map(late, &Dispatch.reconcile_opening(&1, now))

    if Enum.any?(results, &match?({:error, _}, &1)),
      do: {:error, :notification_sweep_incomplete},
      else: :ok
  end
end
