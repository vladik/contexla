defmodule Contexla.Platform.Notifications.Intake do
  @moduledoc false

  import Ecto.Query

  alias Contexla.Applications.Sdk.Notification
  alias Contexla.Platform.{Repo, Secrets}

  alias Contexla.Platform.Notifications.{
    ConditionState,
    Configuration,
    Event,
    Group,
    Recipient,
    Resource,
    Routing
  }

  @max_age 7 * 86_400
  @future_skew 300

  def import_legacy(%Oban.Job{
        id: id,
        attempt: attempt,
        max_attempts: max_attempts,
        inserted_at: queued_at,
        args: %{
          "recipient_id" => recipient_id,
          "subject" => subject,
          "body" => body,
          "metadata" => metadata
        }
      })
      when is_integer(id) do
    Repo.transact(fn ->
      now = Configuration.database_now()
      content = %{subject: subject, body: body, metadata: metadata}
      recipient = with {:ok, uuid} <- Ecto.UUID.cast(recipient_id), do: Repo.get(Recipient, uuid)
      {destination, group} = legacy_destination(recipient, queued_at)

      {status, reason} =
        cond do
          attempt > 1 -> {:uncertain, "legacy_transport_unknown"}
          is_nil(destination) -> {:suppressed, "legacy_destination_unverifiable"}
          validate_routed(content) != :ok -> {:suppressed, "legacy_invalid_content"}
          true -> {:pending, nil}
        end

      content = if status == :pending, do: json(content), else: nil

      insert(%Event{
        routed_key: "legacy-worker",
        kind: :legacy,
        group_key: group,
        occurrence_key: "legacy-delivery/#{id}",
        source_snapshot: Map.put(destination || %{}, "max_attempts", max_attempts || 3),
        occurred_at: queued_at || now,
        accepted_at: now,
        status: status,
        reason: reason,
        legacy_payload: content,
        fingerprint: fingerprint(id)
      })
    end)
  end

  def import_legacy(_job), do: {:error, :invalid_legacy_notification_job}

  defp legacy_destination(%Recipient{group_id: group, id: id, channel: "email"}, _queued_at),
    do: {%{"recipient_key" => id, "destination_revision" => "email"}, group}

  defp legacy_destination(
         %Recipient{group_id: group, id: id, channel: "webhook_url"},
         %DateTime{} = queued_at
       ) do
    with {:ok, usage} <- Secrets.get_usage_for_slot("notification_recipient", id, "address"),
         false <- DateTime.after?(usage.assigned_at || usage.inserted_at, queued_at),
         {_membership, destinations} <- Routing.destinations(group),
         {^id, revision, _} <- Enum.find(destinations, &(elem(&1, 0) == id)),
         true <-
           revision ==
             Routing.destination_revision(
               "webhook_url",
               usage.secret_id,
               1,
               usage.assignment_revision
             ) do
      {%{"recipient_key" => id, "destination_revision" => revision}, group}
    else
      _ -> {nil, group}
    end
  end

  defp legacy_destination(_recipient, _queued_at), do: {nil, nil}

  def submit(source, kind, report) do
    Repo.transact(fn ->
      with %Resource{authority: :central, status: :active, group_id: group} = resource <-
             Routing.find_resource(source),
           true <- not is_nil(group) or (kind == :report and tracked?(resource.id, report.key)),
           now = Configuration.database_now(),
           at = if(kind == :event, do: report.occurred_at, else: report.observed_at),
           :ok <- admit(at, now) do
        if kind == :report and DateTime.before?(at, resource.activated_at) do
          {:ok, :stale}
        else
          snapshot =
            Map.take(source, [:scope, :owner_key, :source_type, :source_id, :application_version])

          content = report |> Map.drop([:routing_stamp]) |> json()

          intent = %Event{
            resource_id: resource.id,
            kind: kind,
            source_snapshot: json(snapshot),
            instance_key: resource.instance_id || resource.target_instance_id,
            group_key: group,
            occurrence_key: "#{kind}:#{report.id}",
            condition_key: report[:key],
            occurred_at: at,
            accepted_at: now,
            content: content,
            routing_stamp: observation_stamp(report[:routing_stamp], at),
            fingerprint: fingerprint(content)
          }

          case report_order(intent, report) do
            :ok -> insert(intent)
            result -> result
          end
        end
      else
        nil -> {:ok, :unconfigured}
        %Resource{} -> {:ok, :unconfigured}
        false -> {:ok, :unconfigured}
        error -> error
      end
    end)
  end

  defp tracked?(resource, key) do
    Repo.exists?(
      from s in ConditionState, where: s.resource_id == ^resource and s.condition_key == ^key
    )
  end

  defp observation_stamp(%{"captured_at" => value} = stamp, at) do
    case DateTime.from_iso8601(value) do
      {:ok, captured, 0} -> if not DateTime.after?(captured, at), do: stamp
      _ -> nil
    end
  end

  defp observation_stamp(_stamp, _at), do: nil

  defp report_order(%Event{kind: :report} = event, report) do
    case Repo.get_by(ConditionState,
           resource_id: event.resource_id,
           condition_key: event.condition_key
         ) do
      %ConditionState{report_order: order} when order > report.order ->
        {:ok, :stale}

      %ConditionState{report_order: order, report_id: id, report_fingerprint: hash}
      when order == report.order and id == report.id and hash == event.fingerprint ->
        {:ok, :duplicate}

      %ConditionState{report_order: order, report_id: id}
      when order == report.order or id == report.id ->
        {:error, :notification_identity_conflict}

      _ ->
        :ok
    end
  end

  defp report_order(_event, _report), do: :ok

  def routed(kind, group_id, content, occurrence_id, source_snapshot \\ %{}) do
    with {:ok, group} <- Ecto.UUID.cast(group_id),
         true <- Repo.exists?(from g in Group, where: g.id == ^group),
         :ok <- validate_routed(content) do
      now = Configuration.database_now()
      content = json(content)

      insert(%Event{
        routed_key: "#{kind}:#{group}",
        kind: kind,
        group_key: group,
        occurrence_key: occurrence_id,
        source_snapshot: json(source_snapshot),
        occurred_at: now,
        accepted_at: now,
        content: if(kind == :legacy, do: nil, else: content),
        legacy_payload: if(kind == :legacy, do: content),
        fingerprint: fingerprint(content)
      })
    else
      :error -> {:error, :group_not_found}
      false -> {:error, :group_not_found}
      error -> error
    end
  end

  def admit(at, now) do
    cond do
      DateTime.before?(at, DateTime.add(now, -@max_age, :second)) ->
        {:error, :expired_notification}

      DateTime.after?(at, DateTime.add(now, @future_skew, :second)) ->
        {:error, :future_notification}

      true ->
        :ok
    end
  end

  defp validate_routed(%{subject: subject, body: body, metadata: metadata}) do
    with true <- Notification.valid_text?(subject, 800) and Notification.valid_text?(body, 32_768),
         false <- String.contains?(subject, ["\r", "\n"]),
         {:ok, encoded} <- Jason.encode(metadata),
         true <- byte_size(encoded) <= 8192 and not String.contains?(encoded, "\\u0000") do
      :ok
    else
      _ -> {:error, :invalid_notification_event}
    end
  end

  defp insert(event) do
    event = %{event | id: Ecto.UUID.generate()}

    with {:ok, _} <- Repo.insert(event, on_conflict: :nothing) do
      existing =
        if event.resource_id do
          Repo.get_by!(Event,
            resource_id: event.resource_id,
            occurrence_key: event.occurrence_key
          )
        else
          Repo.get_by!(Event, routed_key: event.routed_key, occurrence_key: event.occurrence_key)
        end

      cond do
        existing.id == event.id -> {:ok, %{intent_id: event.id, state: :accepted}}
        existing.fingerprint == event.fingerprint -> {:ok, :duplicate}
        true -> {:error, :notification_identity_conflict}
      end
    end
  end

  def json(value), do: value |> Jason.encode!() |> Jason.decode!()

  defp fingerprint(value),
    do: :crypto.hash(:sha256, :erlang.term_to_binary(value, [:deterministic]))
end
