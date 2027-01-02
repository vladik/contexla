defmodule Contexla.Platform.Notifications.Dispatch do
  @moduledoc false

  import Ecto.Query

  alias Contexla.Platform.{AuditLog, Repo}
  alias Contexla.Platform.Execution.Queue
  alias Contexla.Platform.Identity.User

  alias Contexla.Platform.Notifications.{
    ConditionState,
    Configuration,
    Decisions,
    Delivery,
    DeliveryAttempt,
    Event,
    Notifier,
    Recipient,
    Routing,
    SendWorker
  }

  def send(id, cycle, now) do
    case claim(id, cycle, now) do
      {:ok, {%Delivery{} = delivery, attempt}} ->
        began = System.monotonic_time(:millisecond)
        event = Repo.get!(Event, delivery.event_id)

        result =
          with {:ok, recipient} <- eligible(delivery, event, Configuration.database_now()),
               {:ok, address, signing} <-
                 Routing.endpoint(recipient, delivery.destination_revision),
               %{} = content <- transport_content(event) do
            Notifier.deliver_durable(
              recipient.channel,
              address,
              content,
              signing,
              delivery.id
            )
          else
            nil ->
              {:permanent_failure, :delivery_content_unavailable, nil}

            {:error, reason} when reason in [:invalid_credentials, :invalid_webhook_url] ->
              {:permanent_failure, reason, nil}

            {:error, reason} ->
              {:suppressed, reason, nil}
          end

        finish(
          delivery,
          attempt,
          result,
          Configuration.database_now(),
          System.monotonic_time(:millisecond) - began
        )

      {:ok, {:wait, seconds}} ->
        {:snooze, seconds}

      {:ok, :skip} ->
        :ok

      {:error, _} ->
        {:error, :notification_claim_failed}
    end
  end

  defp transport_content(%Event{kind: :legacy, id: id}),
    do: Repo.one(from e in Event, where: e.id == ^id, select: e.legacy_payload)

  defp transport_content(%Event{kind: :event, content: content}), do: content["content"]
  defp transport_content(%Event{content: content}), do: content

  def claim(id, cycle, now) do
    Repo.transact(fn ->
      {delivery, event} = lock_delivery(id)

      case delivery do
        %Delivery{cycle: ^cycle, status: status} when status in [:pending, :retrying] ->
          claim_pending(delivery, event, now)

        _ ->
          {:ok, :skip}
      end
    end)
  end

  defp claim_pending(delivery, event, now) do
    cond do
      delivery.next_attempt_at && DateTime.after?(delivery.next_attempt_at, now) ->
        {:ok, {:wait, max(DateTime.diff(delivery.next_attempt_at, now, :second), 1)}}

      delivery.attempt_count >= delivery.max_attempts ->
        persist_skip(delivery, :exhausted, :budget_exhausted)

      true ->
        case eligible(delivery, event, now) do
          {:ok, _} ->
            number = delivery.attempt_count + 1

            attempt =
              Repo.insert!(%DeliveryAttempt{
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

  def finish(delivery, attempt, {outcome, reason, status}, now, duration) do
    result =
      Repo.transact(fn ->
        {current, event} = lock_delivery(delivery.id)
        attempt = Repo.get!(DeliveryAttempt, attempt.id)

        if attempt.finished_at && attempt.outcome != :uncertain do
          {:ok, :done}
        else
          opening_reconciliation = outcome == :accepted and current.kind == :opening

          Repo.update!(
            Ecto.Changeset.change(attempt,
              outcome: outcome,
              finished_at: now,
              reason:
                if(opening_reconciliation,
                  do: "pending_opening_reconciliation",
                  else: code(reason)
                ),
              transport_status: status,
              duration_ms: duration
            )
          )

          if current.claim_id == attempt.id or
               (outcome == :accepted and is_nil(current.claim_id) and
                  current.cycle == attempt.cycle and
                  current.status in [:pending, :retrying, :uncertain]) do
            finish_claim(current, event, outcome, reason, now)
          else
            {:ok, :done}
          end
        end
      end)

    case result do
      {:ok, :retry} ->
        {:error, :notification_transient_failure}

      {:ok, :done} ->
        if delivery.kind == :opening and outcome == :accepted do
          reconcile_opening(attempt.id, now)
        end

        :ok

      {:error, _} ->
        {:error, :notification_outcome_not_recorded}
    end
  rescue
    _error in [Ecto.ConstraintError, Postgrex.Error] ->
      {:error, :notification_outcome_not_recorded}
  end

  defp finish_claim(delivery, _event, :accepted, _reason, now) do
    with {:ok, _accepted} <-
           save_delivery(delivery,
             status: :accepted,
             accepted_at: now,
             claim_id: nil,
             claim_expires_at: nil,
             last_reason: nil
           ) do
      {:ok, :done}
    end
  end

  defp finish_claim(delivery, _event, result, reason, now) do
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

    next = if retry, do: DateTime.add(now, delay(delivery.id, delivery.attempt_count), :second)

    with {:ok, _} <-
           save_delivery(delivery,
             status: status,
             last_reason: code(reason),
             claim_id: nil,
             claim_expires_at: nil,
             next_attempt_at: next
           ) do
      {:ok, if(retry, do: :retry, else: :done)}
    end
  end

  def reconcile_opening(attempt_id, now) do
    Repo.transact(fn ->
      with %DeliveryAttempt{} = attempt <- Repo.get(DeliveryAttempt, attempt_id),
           {%Delivery{} = delivery, %Event{} = event} <- lock_delivery(attempt.delivery_id),
           %DeliveryAttempt{reason: "pending_opening_reconciliation"} = current <-
             Repo.get(DeliveryAttempt, attempt_id),
           {:ok, reason} <- Decisions.late_opening(delivery, event, now),
           {:ok, _} <- Repo.update(Ecto.Changeset.change(current, reason: code(reason))) do
        {:ok, :reconciled}
      else
        {:error, _} = error -> error
        _ -> {:ok, :skip}
      end
    end)
  rescue
    error in [Ecto.ConstraintError, Postgrex.Error] ->
      _ = error
      {:error, :opening_reconciliation_failed}
  end

  def recover(id, now) do
    Repo.transact(fn ->
      case lock_delivery(id) do
        {%Delivery{status: :processing, claim_expires_at: deadline} = delivery, event} ->
          if DateTime.after?(deadline, now) do
            {:ok, :still_claimed}
          else
            attempt = Repo.get!(DeliveryAttempt, delivery.claim_id)

            Repo.update!(
              Ecto.Changeset.change(attempt,
                outcome: :uncertain,
                reason: "expired_claim",
                finished_at: now
              )
            )

            with {:ok, result} <- finish_claim(delivery, event, :uncertain, :expired_claim, now) do
              if result == :retry,
                do: repair_job(Repo.get!(Delivery, id), now),
                else: {:ok, result}
            end
          end

        {%Delivery{status: status} = delivery, _event} when status in [:pending, :retrying] ->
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
          j.worker == "Contexla.Platform.Notifications.SendWorker" and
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

      SendWorker.new(%{"delivery_id" => delivery.id, "cycle" => delivery.cycle},
        schedule_in: seconds
      )
      |> Queue.enqueue()
    end
  end

  def redeliver(actor, id, now) do
    Repo.transact(fn ->
      case lock_delivery(id) do
        {%Delivery{status: status} = delivery, event}
        when status in [:failed, :exhausted, :uncertain] ->
          with {:ok, _} <- eligible(delivery, event, now),
               {:ok, _, _, policy, _} <- Routing.current(event, now),
               {:ok, saved} <-
                 save_delivery(delivery,
                   status: :pending,
                   cycle: delivery.cycle + 1,
                   max_attempts: policy["max_delivery_attempts"],
                   attempt_count: 0,
                   last_reason: nil,
                   manual_actor_id: actor.user.id,
                   next_attempt_at: nil
                 ),
               {:ok, _} <-
                 AuditLog.record(actor, %{
                   action: "notification_delivery.redelivery",
                   resource_type: "notification_delivery",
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

  def delay(id, attempt) do
    jitter = :erlang.phash2({id, attempt}, 15)
    min(900, 30 * Integer.pow(2, min(max(attempt - 1, 0), 5)) + jitter)
  end

  defp lock_delivery(id) do
    case Repo.get(Delivery, id) do
      nil ->
        {nil, nil}

      %{event_id: event_id} ->
        event = Repo.get!(Event, event_id)
        Decisions.lock_resource(event.resource_id)
        event = Repo.one(from e in Event, where: e.id == ^event_id, lock: "FOR UPDATE")
        {Repo.one(from d in Delivery, where: d.id == ^id, lock: "FOR UPDATE"), event}
    end
  end

  defp eligible(delivery, event, now) do
    with :ok <- manual_allowed(delivery),
         {:ok, resource, group, policy, _} <- Routing.current(event, now),
         true <- Decisions.current_activation?(resource, event.occurred_at),
         :ok <- policy_allows(event, policy),
         :ok <- episode_allows(delivery, event, policy, now),
         %Recipient{group_id: ^group} = recipient <- Repo.get(Recipient, delivery.recipient_key),
         {_revision, destinations} <- Routing.destinations(group),
         true <- Enum.any?(destinations, &Decisions.matches?(&1, delivery)) do
      {:ok, recipient}
    else
      {:error, _} = error -> error
      _ -> {:error, :destination_or_source_changed}
    end
  end

  defp manual_allowed(%{manual_actor_id: nil, cycle: 1}), do: :ok
  defp manual_allowed(%{manual_actor_id: nil}), do: {:error, :unauthorized_actor}

  defp manual_allowed(%{manual_actor_id: id}) do
    case Repo.get(User, id) do
      %User{role: :admin, deactivated_at: nil} -> :ok
      _ -> {:error, :unauthorized_actor}
    end
  end

  defp policy_allows(_event, %{"delivery_enabled" => false}), do: {:error, :muted}
  defp policy_allows(%{kind: :opening}, %{"opening" => false}), do: {:error, :opening_disabled}
  defp policy_allows(%{kind: :recovery}, %{"recovery" => false}), do: {:error, :recovery_disabled}

  defp policy_allows(%{kind: :reminder}, %{"reminders_enabled" => false}),
    do: {:error, :reminders_disabled}

  defp policy_allows(%{kind: :event, content: content}, policy) do
    types = policy["event_types"]
    severities = policy["severities"]

    if content["outcome"] in policy["event_outcomes"] and
         (severities == [] or content["severity"] in severities) and
         (types == [] or content["type"] in types) and
         (content["classification"] == "ordinary" or content["type"] in types),
       do: :ok,
       else: {:error, :event_filtered}
  end

  defp policy_allows(_event, _policy), do: :ok

  defp episode_allows(%{episode_id: nil}, _event, _policy, _now), do: :ok

  defp episode_allows(delivery, event, policy, now) do
    state =
      Repo.get_by(ConditionState,
        resource_id: event.resource_id,
        condition_key: event.condition_key
      )

    expected = if delivery.kind == :recovery, do: :cleared, else: :active

    cond do
      is_nil(state) or state.episode_id != delivery.episode_id or state.status != expected ->
        {:error, :episode_obsolete}

      delivery.kind == :recovery ->
        :ok

      true ->
        ConditionState.contact_allowed(state, policy, now)
    end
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
