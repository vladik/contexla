defmodule Contexla.Platform.Delivery.Engine do
  @moduledoc false
  import Ecto.Query

  alias Contexla.Platform.{AuditLog, Repo}
  alias Contexla.Platform.Delivery.{Attempt, Record, SendWorker, Transport}
  alias Contexla.Platform.Execution.Queue

  def now do
    %{rows: [[now]]} = Repo.query!("SELECT clock_timestamp()")
    now
  end

  def enqueue(id, cycle, opts \\ []) do
    SendWorker.new(%{"delivery_id" => id, "cycle" => cycle}, opts) |> Queue.enqueue()
  end

  def submit(owner, attrs) do
    type = owner.resource_type()
    ^owner = owner(type)

    Repo.transact(fn ->
      id = Ecto.UUID.generate()
      now = now()
      attrs = Map.merge(attrs, %{id: id, resource_type: type, inserted_at: now, updated_at: now})

      case Repo.insert_all(Record, [attrs], on_conflict: :nothing) do
        {1, _} when attrs.status == :pending ->
          with {:ok, _job} <- enqueue(id, 1), do: {:ok, :created}

        {1, _} ->
          {:ok, :created}

        {0, _} ->
          {:ok, :duplicate}
      end
    end)
  end

  def send(owner, id, cycle, now) do
    case claim(owner, id, cycle, now) do
      {:ok, {%Record{} = delivery, attempt}} ->
        began = System.monotonic_time(:millisecond)

        result =
          case owner.prepare(delivery) do
            {:ok, request} -> Transport.execute(request, delivery.id)
            {:permanent_failure, reason} -> {:permanent_failure, reason, nil}
            {:error, reason} -> {:suppressed, reason, nil}
          end

        finish(
          owner,
          delivery,
          attempt,
          result,
          now(),
          System.monotonic_time(:millisecond) - began
        )

      {:ok, {:wait, seconds}} ->
        {:snooze, seconds}

      {:ok, :skip} ->
        :ok

      {:error, _} ->
        {:error, :delivery_claim_failed}
    end
  end

  def lock_delivery(owner, id) do
    type = owner.resource_type()

    with %Record{resource_type: ^type} = delivery <- Repo.get(Record, id),
         {:ok, context} <- owner.lock_resource(delivery),
         %Record{} = locked <- Repo.one(from d in Record, where: d.id == ^id, lock: "FOR UPDATE") do
      {locked, context}
    else
      _ -> {nil, nil}
    end
  end

  def worker_names do
    [
      Oban.Worker.to_string(SendWorker)
      | Application.get_env(:contexla, :legacy_delivery_worker_names, [])
    ]
  end

  def repair(now) do
    running_since = DateTime.add(now, -60, :second)

    ids =
      Repo.all(
        from d in Record,
          as: :delivery,
          where:
            (d.status == :processing and d.claim_expires_at <= ^now) or
              (d.status in [:pending, :retrying] and
                 (is_nil(d.next_attempt_at) or d.next_attempt_at <= ^now) and
                 not exists(
                   from j in Oban.Job,
                     where:
                       j.worker in ^worker_names() and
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
          select: {d.id, d.resource_type}
      )

    Enum.map(ids, fn {id, type} -> recover(owner(type), id, now) end)
  end

  def owner(type), do: Application.fetch_env!(:contexla, :delivery_owners) |> Map.fetch!(type)

  def claim(owner, id, cycle, now) do
    Repo.transact(fn ->
      {delivery, event} = lock_delivery(owner, id)

      case delivery do
        %Record{cycle: ^cycle, status: status} when status in [:pending, :retrying] ->
          claim_pending(owner, delivery, event, now)

        _ ->
          {:ok, :skip}
      end
    end)
  end

  defp claim_pending(owner, delivery, event, now) do
    cond do
      delivery.next_attempt_at && DateTime.after?(delivery.next_attempt_at, now) ->
        {:ok, {:wait, max(DateTime.diff(delivery.next_attempt_at, now, :second), 1)}}

      delivery.attempt_count >= delivery.max_attempts ->
        persist_skip(delivery, :exhausted, :budget_exhausted)

      true ->
        case owner.eligible(delivery, event, now) do
          {:ok, _} ->
            number = delivery.attempt_count + 1

            attempt =
              Repo.insert!(%Attempt{
                delivery_id: delivery.id,
                cycle: delivery.cycle,
                number: number,
                actor_user_id: delivery.manual_actor_id,
                claimed_at: now,
                origin: if(delivery.manual_actor_id, do: :manual, else: :automatic)
              })

            {:ok, claimed} =
              save_delivery(delivery,
                status: :processing,
                attempt_count: number,
                claim_id: attempt.id,
                claim_expires_at: DateTime.add(now, 60, :second),
                next_attempt_at: nil
              )

            {:ok, {claimed, attempt}}

          {:error, reason} ->
            persist_skip(delivery, :suppressed, reason)
        end
    end
  end

  def finish(owner, delivery, attempt, {outcome, reason, status}, now, duration) do
    result =
      Repo.transact(fn ->
        {current, event} = lock_delivery(owner, delivery.id)
        attempt = Repo.get!(Attempt, attempt.id)

        if attempt.finished_at && attempt.outcome != :uncertain do
          {:ok, :done}
        else
          marker = if outcome == :accepted, do: owner.accepted_marker(current)

          Repo.update!(
            Ecto.Changeset.change(attempt,
              outcome: outcome,
              finished_at: now,
              reason: marker || code(reason),
              transport_status: status,
              duration_ms: duration
            )
          )

          if current.claim_id == attempt.id or
               (outcome == :accepted and is_nil(current.claim_id) and
                  current.cycle == attempt.cycle and
                  current.status in [:pending, :retrying, :uncertain]) do
            finish_claim(current, event, outcome, reason, status, now)
          else
            {:ok, :done}
          end
        end
      end)

    case result do
      {:ok, :retry} ->
        {:error, :delivery_transient_failure}

      {:ok, :done} ->
        if outcome == :accepted, do: owner.after_accept(delivery, attempt, now)

        :ok

      {:error, _} ->
        {:error, :delivery_outcome_not_recorded}
    end
  rescue
    _error in [Ecto.ConstraintError, Postgrex.Error] ->
      {:error, :delivery_outcome_not_recorded}
  end

  defp finish_claim(delivery, _event, :accepted, _reason, transport_status, now) do
    with {:ok, _accepted} <-
           save_delivery(delivery,
             status: :accepted,
             accepted_at: now,
             last_transport_status: transport_status,
             claim_id: nil,
             claim_expires_at: nil,
             last_reason: nil
           ) do
      {:ok, :done}
    end
  end

  defp finish_claim(delivery, _event, result, reason, transport_status, now) do
    retry =
      result in [:transient_failure, :uncertain] and
        delivery.attempt_count < delivery.max_attempts

    status =
      case result do
        _ when retry -> :retrying
        :transient_failure -> :exhausted
        :permanent_failure -> :failed
        :suppressed -> :suppressed
        :uncertain -> :uncertain
      end

    next =
      if retry,
        do:
          DateTime.add(
            now,
            delay(delivery.id, delivery.attempt_count, delivery.retry_snapshot),
            :second
          )

    with {:ok, _} <-
           save_delivery(delivery,
             status: status,
             last_reason: code(reason),
             last_transport_status: transport_status,
             claim_id: nil,
             claim_expires_at: nil,
             next_attempt_at: next
           ) do
      {:ok, if(retry, do: :retry, else: :done)}
    end
  end

  def recover(owner, id, now) do
    Repo.transact(fn ->
      case lock_delivery(owner, id) do
        {%Record{status: :processing, claim_expires_at: deadline} = delivery, event} ->
          if DateTime.after?(deadline, now) do
            {:ok, :still_claimed}
          else
            attempt = Repo.get!(Attempt, delivery.claim_id)

            Repo.update!(
              Ecto.Changeset.change(attempt,
                outcome: :uncertain,
                reason: "expired_claim",
                finished_at: now
              )
            )

            with {:ok, result} <-
                   finish_claim(delivery, event, :uncertain, :expired_claim, nil, now) do
              if result == :retry,
                do: repair_job(Repo.get!(Record, id), now),
                else: {:ok, result}
            end
          end

        {%Record{status: status} = delivery, _event} when status in [:pending, :retrying] ->
          repair_job(delivery, now)

        _ ->
          {:ok, :skip}
      end
    end)
  end

  defp repair_job(delivery, now) do
    still_running = DateTime.add(now, -60, :second)

    query =
      from j in Oban.Job,
        where:
          j.worker in ^worker_names() and
            (j.state in ["available", "scheduled", "retryable"] or
               (j.state == "executing" and j.attempted_at > ^still_running)) and
            fragment(
              "? @> ?",
              j.args,
              ^%{"delivery_id" => delivery.id, "cycle" => delivery.cycle}
            )

    if Repo.exists?(query) do
      {:ok, :already_queued}
    else
      seconds =
        if delivery.next_attempt_at,
          do: max(DateTime.diff(delivery.next_attempt_at, now, :second), 0),
          else: 0

      enqueue(delivery.id, delivery.cycle, schedule_in: seconds)
    end
  end

  def redeliver(owner, actor, id, now) do
    Repo.transact(fn ->
      case lock_delivery(owner, id) do
        {%Record{status: status} = delivery, event}
        when status in [:failed, :exhausted, :uncertain] ->
          with {:ok, actor, max_attempts} <- owner.redelivery_options(actor, delivery, event, now),
               {:ok, saved} <-
                 save_delivery(delivery,
                   status: :pending,
                   cycle: delivery.cycle + 1,
                   max_attempts: max_attempts,
                   attempt_count: 0,
                   last_reason: nil,
                   last_transport_status: nil,
                   manual_actor_id: actor.user.id,
                   next_attempt_at: nil
                 ),
               {:ok, _} <-
                 AuditLog.record(actor, %{
                   action: "delivery.redelivery",
                   resource_type: "delivery",
                   resource_id: id,
                   metadata: %{"cycle" => saved.cycle}
                 }),
               {:ok, _} <- repair_job(saved, now) do
            {:ok, saved}
          end

        _ ->
          {:error, :redelivery_unavailable}
      end
    end)
  end

  def delay(id, attempt, snapshot \\ %{}) do
    jitter = :erlang.phash2({id, attempt}, 15)
    cap = Map.get(snapshot, "cap_seconds", 900)
    initial = Map.get(snapshot, "initial_seconds", 30)
    min(cap, initial * Integer.pow(2, min(max(attempt - 1, 0), 5)) + jitter)
  end

  defp persist_skip(delivery, status, reason) do
    with {:ok, _} <-
           save_delivery(delivery,
             status: status,
             last_reason: code(reason),
             next_attempt_at: nil
           ),
         do: {:ok, :skip}
  end

  defp save_delivery(delivery, attrs), do: Repo.update(Ecto.Changeset.change(delivery, attrs))
  defp code(nil), do: nil
  defp code(reason), do: Atom.to_string(reason)
end
