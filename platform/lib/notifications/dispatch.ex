defmodule Contexla.Platform.Notifications.Dispatch do
  @moduledoc false
  @behaviour Contexla.Platform.Delivery.Owner

  import Ecto.Query
  alias Contexla.Platform.{Identity, Repo}
  alias Contexla.Platform.Delivery.{Attempt, Engine, Record}
  alias Contexla.Platform.Identity.User
  alias Contexla.Platform.Notifications.{ConditionState, Decisions, Event, Recipient, Routing}

  @impl true
  def resource_type, do: "notification_event"

  @impl true
  def lock_resource(delivery) do
    with %Event{} = event <- Repo.get(Event, delivery.resource_id) do
      Decisions.lock_resource(event.resource_id)
      {:ok, Repo.one(from e in Event, where: e.id == ^event.id, lock: "FOR UPDATE")}
    end
  end

  @impl true
  def prepare(delivery) do
    event = Repo.get!(Event, delivery.resource_id)

    with {:ok, recipient} <- eligible(delivery, event, Engine.now()),
         {:ok, address, signing} <- Routing.endpoint(recipient, delivery.destination_revision),
         %{} = content <- transport_content(event),
         {:ok, _} <- eligible(delivery, event, Engine.now()) do
      case recipient.channel do
        "email" ->
          {:ok, {:email, address, content}}

        "webhook_url" ->
          payload = Map.take(content, ["subject", "body"])

          {:ok,
           {:signed_http, address, Map.put(payload, "metadata", content["metadata"] || %{}),
            signing, []}}
      end
    else
      nil ->
        {:permanent_failure, :delivery_content_unavailable}

      {:error, reason} when reason in [:invalid_credentials, :invalid_webhook_url] ->
        {:permanent_failure, reason}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @impl true
  def accepted_marker(%Record{purpose: "opening"}), do: "pending_opening_reconciliation"
  def accepted_marker(_delivery), do: nil

  @impl true
  def after_accept(%Record{purpose: "opening"}, attempt, now),
    do: reconcile_opening(attempt.id, now)

  def after_accept(_delivery, _attempt, _now), do: :ok

  @impl true
  def redelivery_options(actor, delivery, event, now) do
    with {:ok, %{role: :admin} = actor} <- Identity.refresh_user_context(actor),
         {:ok, _} <- eligible(delivery, event, now),
         {:ok, _, _, policy, _} <- Routing.current(event, now) do
      {:ok, actor, policy["max_delivery_attempts"]}
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :unauthorized_actor}
    end
  end

  def redeliver(actor, id, now), do: Engine.redeliver(__MODULE__, actor, id, now)

  defp transport_content(%Event{kind: :legacy, id: id}),
    do: Repo.one(from e in Event, where: e.id == ^id, select: e.legacy_payload)

  defp transport_content(%Event{kind: :event, content: content}), do: content["content"]
  defp transport_content(%Event{content: content}), do: content

  def reconcile_opening(attempt_id, now) do
    Repo.transact(fn ->
      with %Attempt{} = attempt <- Repo.get(Attempt, attempt_id),
           {%Record{} = delivery, %Event{} = event} <-
             Engine.lock_delivery(__MODULE__, attempt.delivery_id),
           %Attempt{reason: "pending_opening_reconciliation"} = current <-
             Repo.get(Attempt, attempt_id),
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

  @impl true
  def eligible(delivery, event, now) do
    with :ok <- manual_allowed(delivery),
         {:ok, resource, group, policy, _} <- Routing.current(event, now),
         true <- Decisions.current_activation?(resource, event.occurred_at),
         :ok <- policy_allows(event, policy),
         :ok <- episode_allows(delivery, event, policy, now),
         %Recipient{group_id: ^group} = recipient <- Repo.get(Recipient, delivery.destination_id),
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

  defp episode_allows(%{correlation_id: nil}, _event, _policy, _now), do: :ok

  defp episode_allows(delivery, event, policy, now) do
    state =
      Repo.get_by(ConditionState,
        resource_id: event.resource_id,
        condition_key: event.condition_key
      )

    expected = if delivery.purpose == "recovery", do: :cleared, else: :active

    cond do
      is_nil(state) or state.episode_id != delivery.correlation_id or state.status != expected ->
        {:error, :episode_obsolete}

      delivery.purpose == "recovery" ->
        :ok

      true ->
        ConditionState.contact_allowed(state, policy, now)
    end
  end

  defp code(nil), do: nil
  defp code(reason), do: Atom.to_string(reason)
end
