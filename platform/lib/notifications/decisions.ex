defmodule Contexla.Platform.Notifications.Decisions do
  @moduledoc false

  import Ecto.Query

  alias Contexla.Platform.Delivery.{Record, Attempt, Engine}

  alias Contexla.Platform.Repo

  alias Contexla.Platform.Notifications.{
    ConditionState,
    Event,
    Resource,
    Routing
  }

  def process(id, now) do
    Repo.transact(fn ->
      case Repo.get(Event, id) do
        %Event{status: :pending} = input ->
          lock_resource(input.resource_id)

          case Repo.one(from e in Event, where: e.id == ^id, lock: "FOR UPDATE") do
            %Event{status: :pending} = event -> decide(event, now)
            _ -> {:ok, :already_processed}
          end

        _ ->
          {:ok, :already_processed}
      end
    end)
  rescue
    _error in [Ecto.ConstraintError, Postgrex.Error] -> {:error, :notification_processing_failed}
  end

  def due(id, now) do
    Repo.transact(fn ->
      case Repo.get(ConditionState, id) do
        %ConditionState{resource_id: rid} ->
          lock_resource(rid)

          case Repo.get(ConditionState, id) do
            %ConditionState{status: :active, due_at: %DateTime{} = due} = state ->
              if DateTime.after?(due, now), do: {:ok, :not_due}, else: reminder(state, now)

            _ ->
              {:ok, :not_due}
          end

        nil ->
          {:ok, :not_due}
      end
    end)
  end

  def late_opening(%Record{purpose: "opening"} = delivery, event, now) do
    lock_resource(event.resource_id)

    case Repo.get_by(ConditionState,
           resource_id: event.resource_id,
           condition_key: event.condition_key
         ) do
      %ConditionState{episode_id: episode, status: :cleared} = state
      when episode == delivery.correlation_id ->
        case {Routing.current(event, now), transition(state.episode_id, :recovery)} do
          {{:ok, resource, group, policy, _}, %Event{} = recovery} ->
            {_membership, destinations} = Routing.destinations(group)
            destination = Enum.find(destinations, &matches?(&1, delivery))

            initially_suppressed =
              get_in(recovery.policy_snapshot, [
                "suppressed_destinations",
                delivery.destination_id
              ]) ==
                delivery.destination_revision

            suppressed_late =
              Repo.exists?(
                from a in Attempt,
                  where: a.delivery_id == ^delivery.id and a.reason == "late_opening_suppressed"
              )

            if destination && current_activation?(resource, event.occurred_at) &&
                 policy["delivery_enabled"] && policy["recovery"] &&
                 not initially_suppressed && not suppressed_late do
              with {:ok, _} <- targets(recovery, [destination], policy),
                   {:ok, _} <-
                     finish(
                       recovery,
                       :targeted,
                       nil,
                       recovery.policy_snapshot,
                       recovery.group_key
                     ) do
                {:ok, :late_opening_recovered}
              end
            else
              {:ok, :late_opening_suppressed}
            end

          _ ->
            {:ok, :late_opening_suppressed}
        end

      %ConditionState{episode_id: episode, status: :active} = state
      when episode == delivery.correlation_id ->
        case Routing.current(event, now) do
          {:ok, _, _, policy, _} when is_nil(state.due_at) ->
            if state.reminder_count < policy["max_reminders"] do
              update_due(state, next_due(policy, now))
            end

          _ ->
            :ok
        end

        {:ok, :opening_accepted}

      _ ->
        {:ok, :late_opening_obsolete}
    end
  end

  def late_opening(_delivery, _event, _now), do: {:ok, nil}

  def lock_resource(nil), do: nil
  def lock_resource(id), do: Repo.one(from r in Resource, where: r.id == ^id, lock: "FOR UPDATE")

  def matches?({id, rev, _}, delivery),
    do: id == delivery.destination_id and rev == delivery.destination_revision

  def current_activation?(nil, _at), do: true

  def current_activation?(%{activated_at: %DateTime{} = boundary}, at),
    do: not DateTime.before?(at, boundary)

  def current_activation?(_resource, _at), do: false

  defp decide(event, now) do
    case Routing.current(event, now) do
      {:ok, resource, group, policy, definition} ->
        snapshot = %{
          "settings" => policy,
          "revision" => definition.revision,
          "policy_id" => definition.id,
          "resource_revision" => resource && resource.revision
        }

        cond do
          not current_activation?(resource, event.occurred_at) ->
            finish(event, :suppressed, "before_activation", snapshot, group)

          event.kind == :report ->
            condition(event, resource, group, policy, snapshot, now)

          true ->
            independent(event, group, policy, snapshot)
        end

      {:error, reason} ->
        finish(event, :suppressed, Atom.to_string(reason), nil, event.group_key)
    end
  end

  defp independent(event, group, policy, snapshot) do
    payload = event.content
    type = payload["type"]

    reason =
      cond do
        is_nil(group) ->
          "no_group"

        not policy["delivery_enabled"] ->
          "muted"

        event.kind in [:legacy, :test] ->
          nil

        payload["outcome"] not in policy["event_outcomes"] ->
          "outcome_filtered"

        policy["severities"] != [] and payload["severity"] not in policy["severities"] ->
          "severity_filtered"

        policy["event_types"] != [] and type not in policy["event_types"] ->
          "event_filtered"

        payload["classification"] != "ordinary" and type not in policy["event_types"] ->
          "event_filtered"

        true ->
          nil
      end

    if reason do
      finish(event, :suppressed, reason, snapshot, group)
    else
      {_membership, destinations} = Routing.destinations(group)
      destinations = restrict_legacy_destination(destinations, event.source_snapshot)

      with {:ok, saved} <- finish(event, :targeted, nil, snapshot, group),
           {:ok, count} <- targets(saved, destinations, policy) do
        if count == 0,
          do: finish(saved, :suppressed, "no_recipient", snapshot, group),
          else: {:ok, saved}
      end
    end
  end

  defp restrict_legacy_destination(destinations, %{
         "recipient_key" => id,
         "destination_revision" => revision
       }),
       do:
         Enum.filter(destinations, fn {key, current, _} -> key == id and current == revision end)

  defp restrict_legacy_destination(destinations, _), do: destinations

  defp condition(event, resource, group, policy, snapshot, now) do
    payload = event.content

    state =
      Repo.get_by(ConditionState, resource_id: resource.id, condition_key: event.condition_key)

    order = payload["order"]

    cond do
      state && order < state.report_order ->
        finish(event, :rejected, "stale_report", snapshot, group)

      state && order == state.report_order ->
        if state.report_id == payload["id"] and state.report_fingerprint == event.fingerprint,
          do: {:ok, Repo.delete!(event)},
          else: finish(event, :rejected, "report_order_conflict", snapshot, group)

      state && payload["id"] == state.report_id ->
        finish(event, :rejected, "report_identity_conflict", snapshot, group)

      payload["status"] == "active" ->
        active(event, state, resource, group, policy, snapshot, now)

      true ->
        close(event, state, resource, group, policy, snapshot, now)
    end
  end

  defp active(event, state, resource, group, policy, snapshot, now) do
    continuing =
      state && state.status == :active && current_activation?(resource, state.observed_at)

    episode = if continuing, do: state.episode_id, else: Ecto.UUID.generate()
    due = if continuing, do: state.due_at || next_due(policy, now), else: next_due(policy, now)
    initial = if continuing, do: transition(episode, :opening)
    state = state || %ConditionState{resource_id: resource.id, condition_key: event.condition_key}

    state =
      upsert_state(state, event, %{
        status: :active,
        episode_id: episode,
        due_at: due,
        reminder_count: if(continuing, do: state.reminder_count, else: 0)
      })

    opening =
      initial ||
        transition_event(event, state, :opening, snapshot, group, now, "opening:#{episode}")

    {membership, destinations} = Routing.destinations(group)

    destinations =
      Enum.filter(destinations, fn destination ->
        Routing.fresh?(event.routing_stamp, resource, membership, destination)
      end)

    reason =
      cond do
        not policy["delivery_enabled"] ->
          "muted"

        not policy["opening"] ->
          "opening_disabled"

        destinations == [] ->
          "no_fresh_destination"

        true ->
          case ConditionState.contact_allowed(state, policy, now) do
            :ok -> nil
            {:error, reason} -> Atom.to_string(reason)
          end
      end

    if reason do
      Repo.update!(
        Ecto.Changeset.change(state,
          suppression_count: state.suppression_count + 1,
          suppression_reason: reason,
          due_at: earlier(due, unmute_due(policy, now))
        )
      )

      if is_nil(initial),
        do:
          finish(
            opening,
            :suppressed,
            reason,
            Map.put(snapshot, "initial_suppression", reason),
            group
          )

      {:ok, Repo.delete!(event)}
    else
      with {:ok, count} <- targets(opening, destinations, policy) do
        if count > 0,
          do: finish(opening, :targeted, nil, opening.policy_snapshot, opening.group_key)

        {:ok, Repo.delete!(event)}
      end
    end
  end

  defp close(event, state, resource, group, policy, snapshot, now) do
    active = state && state.status == :active && current_activation?(resource, state.observed_at)
    state = state || %ConditionState{resource_id: resource.id, condition_key: event.condition_key}
    status = if event.content["status"] == "invalidated", do: :invalidated, else: :cleared
    state = upsert_state(state, event, %{status: status, due_at: nil})

    if active do
      cancel_obsolete(state.episode_id)

      if status == :cleared do
        recovery =
          transition_event(
            event,
            state,
            :recovery,
            snapshot,
            group,
            now,
            "recovery:#{state.episode_id}"
          )

        destinations = accepted_destinations(state.episode_id, group)

        reason =
          cond do
            not policy["delivery_enabled"] -> "muted"
            not policy["recovery"] -> "recovery_disabled"
            destinations == [] -> "awaiting_accepted_opening"
            true -> nil
          end

        if reason do
          withheld = Map.new(destinations, fn {id, revision, _} -> {id, revision} end)

          finish(
            recovery,
            :suppressed,
            reason,
            Map.put(snapshot, "suppressed_destinations", withheld),
            group
          )

          {:ok, Repo.delete!(event)}
        else
          with {:ok, _} <- targets(recovery, destinations, policy) do
            finish(recovery, :targeted, nil, snapshot, group)
            {:ok, Repo.delete!(event)}
          end
        end
      else
        finish(event, :suppressed, "condition_invalidated", snapshot, group)
      end
    else
      {:ok, Repo.delete!(event)}
    end
  end

  defp upsert_state(state, event, attrs) do
    payload = event.content
    valid_until = parse_time(payload["valid_until"])

    state
    |> Ecto.Changeset.change(
      Map.merge(attrs, %{
        report_id: payload["id"],
        report_order: payload["order"],
        report_fingerprint: event.fingerprint,
        observed_at: event.occurred_at,
        valid_until: valid_until,
        severity: payload["severity"],
        content: %{"message" => payload["content"], "routing_stamp" => event.routing_stamp}
      })
    )
    |> Repo.insert_or_update!()
  end

  defp transition_event(event, state, kind, snapshot, group, now, key) do
    Repo.insert!(%Event{
      resource_id: state.resource_id,
      kind: kind,
      occurrence_key: key,
      episode_id: state.episode_id,
      condition_key: state.condition_key,
      source_snapshot: event.source_snapshot,
      instance_key: event.instance_key,
      group_key: group,
      policy_snapshot: snapshot,
      occurred_at: event.occurred_at,
      accepted_at: now,
      content: event.content["content"],
      status: :suppressed
    })
  end

  defp reminder(state, now) do
    opening = transition(state.episode_id, :opening)

    with %Event{} <- opening,
         {:ok, resource, group, policy, definition} <- Routing.current(opening, now),
         true <- current_activation?(resource, state.observed_at),
         :ok <- ConditionState.contact_allowed(state, policy, now) do
      plan_due(state, opening, resource, group, policy, definition, now)
    else
      _ -> update_due(state, nil)
    end
  end

  defp plan_due(state, opening, resource, group, policy, definition, now) do
    if policy["delivery_enabled"] do
      {membership, available} = Routing.destinations(group)

      confirmed =
        Enum.filter(
          available,
          &Routing.fresh?(state.content["routing_stamp"], resource, membership, &1)
        )

      accepted = accepted_destinations(state.episode_id, group)
      remaining = policy["reminders_enabled"] && state.reminder_count < policy["max_reminders"]

      with {:ok, opens} <-
             targets(opening, if(policy["opening"], do: confirmed, else: []), policy) do
        cond do
          opens > 0 ->
            update_due(state, if(remaining, do: next_due(policy, now)))

          remaining and accepted != [] ->
            snapshot = %{
              "settings" => policy,
              "policy_id" => definition.id,
              "revision" => definition.revision,
              "resource_revision" => resource.revision
            }

            count = state.reminder_count + 1

            reminder =
              transition_event(
                %{opening | content: %{"content" => state.content["message"]}, occurred_at: now},
                state,
                :reminder,
                snapshot,
                group,
                now,
                "reminder:#{state.episode_id}:#{count}"
              )

            with {:ok, _} <- targets(reminder, accepted, policy) do
              finish(reminder, :targeted, nil, snapshot, group)

              Repo.update(
                Ecto.Changeset.change(state,
                  reminder_count: count,
                  due_at: if(count < policy["max_reminders"], do: next_due(policy, now))
                )
              )
            end

          true ->
            update_due(state, nil)
        end
      end
    else
      update_due(state, unmute_due(policy, now))
    end
  end

  defp transition(episode, type), do: Repo.get_by(Event, episode_id: episode, kind: type)

  defp accepted_destinations(episode, group) do
    {_membership, destinations} = Routing.destinations(group)

    accepted =
      Repo.all(
        from d in deliveries_query(),
          as: :delivery,
          where: d.correlation_id == ^episode and d.purpose == "opening",
          where:
            d.status == :accepted or
              exists(
                from a in Attempt,
                  where: a.delivery_id == parent_as(:delivery).id and a.outcome == :accepted
              )
      )

    Enum.filter(destinations, fn destination ->
      Enum.any?(accepted, &matches?(destination, &1))
    end)
  end

  defp cancel_obsolete(episode) do
    from(d in deliveries_query(),
      where:
        d.correlation_id == ^episode and d.purpose in ["opening", "reminder"] and
          d.status in [:pending, :retrying]
    )
    |> Repo.update_all(
      set: [status: :suppressed, last_reason: "condition_closed", next_attempt_at: nil]
    )
  end

  defp targets(event, destinations, policy) do
    Enum.reduce_while(destinations, {:ok, 0}, fn destination, {:ok, count} ->
      case target(event, destination, policy) do
        {:ok, inserted} -> {:cont, {:ok, count + inserted}}
        error -> {:halt, error}
      end
    end)
  end

  defp target(event, {id, revision, label}, policy) do
    now = DateTime.utc_now()
    delivery_id = Ecto.UUID.generate()

    max_attempts =
      min(policy["max_delivery_attempts"], event.source_snapshot["max_attempts"] || 10)

    {count, _} =
      Repo.insert_all(
        Record,
        [
          %{
            id: delivery_id,
            resource_type: "notification_event",
            resource_id: event.id,
            destination_type: "notification_recipient",
            destination_id: id,
            destination_revision: revision,
            destination_label: label,
            purpose: Atom.to_string(event.kind),
            correlation_id: event.episode_id,
            max_attempts: max_attempts,
            retry_snapshot: %{"initial_seconds" => 30, "cap_seconds" => 900},
            inserted_at: now,
            updated_at: now
          }
        ],
        on_conflict: :nothing
      )

    if count == 1 do
      with {:ok, _job} <-
             Engine.enqueue(delivery_id, 1),
           do: {:ok, 1}
    else
      existing =
        Repo.get_by(deliveries_query(),
          resource_id: event.id,
          destination_id: id,
          destination_revision: revision
        )

      case existing do
        %Record{
          status: :suppressed,
          attempt_count: used,
          max_attempts: limit,
          last_reason: reason
        }
        when event.kind == :opening and used < limit and
               reason in ["muted", "stale_observation", "severity_filtered"] ->
          with {:ok, resumed} <-
                 Repo.update(Ecto.Changeset.change(existing, status: :pending, last_reason: nil)),
               {:ok, _} <-
                 Engine.enqueue(resumed.id, resumed.cycle) do
            {:ok, 1}
          end

        _ ->
          {:ok, 0}
      end
    end
  end

  defp finish(event, status, reason, snapshot, group) do
    Repo.update(
      Ecto.Changeset.change(event,
        status: status,
        reason: reason,
        policy_snapshot: snapshot,
        group_key: group
      )
    )
  end

  defp next_due(%{"reminders_enabled" => true, "reminder_interval_seconds" => seconds}, now),
    do: DateTime.add(now, seconds, :second)

  defp next_due(_policy, _now), do: nil

  defp earlier(nil, other), do: other
  defp earlier(due, nil), do: due
  defp earlier(due, other), do: if(DateTime.before?(due, other), do: due, else: other)

  defp unmute_due(policy, now) do
    case parse_time(policy["muted_until"]) do
      %DateTime{} = deadline -> if DateTime.after?(deadline, now), do: deadline
      _ -> nil
    end
  end

  defp update_due(state, due), do: Repo.update(Ecto.Changeset.change(state, due_at: due))

  defp parse_time(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, time, _} -> time
      _ -> nil
    end
  end

  defp parse_time(_value), do: nil

  defp deliveries_query, do: Record.for_resource("notification_event")
end
