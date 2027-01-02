defmodule Contexla.Platform.Webhooks.Deliveries do
  @moduledoc false
  @behaviour Contexla.Platform.Delivery.Owner

  import Ecto.Query

  alias Contexla.Platform.{Applications, Identity, Repo, Secrets}
  alias Contexla.Platform.Applications.Instance
  alias Contexla.Platform.Delivery.{Engine, History, Record}
  alias Contexla.Platform.Identity.User
  alias Contexla.Platform.Webhooks.{Endpoint, Endpoints}

  @resource_type "webhook_event"
  @destination_type "webhook_endpoint"
  @max_attempts 5

  @impl true
  def resource_type, do: @resource_type

  def fan_out(instance_id, run_id, event_type, occurred_at, cutoff) do
    Repo.transact(fn ->
      endpoints =
        Repo.all(
          from e in Endpoint,
            where:
              e.application_instance_id == ^instance_id and e.enabled and
                e.inserted_at <= ^cutoff and ^event_type in e.events,
            order_by: e.id,
            lock: "FOR SHARE"
        )

      Enum.reduce_while(endpoints, {:ok, :queued}, fn endpoint, _ ->
        case target(endpoint, run_id, event_type, occurred_at, cutoff) do
          {:ok, _} = ok -> {:cont, ok}
          {:error, _} = error -> {:halt, error}
        end
      end)
    end)
  end

  defp target(endpoint, run_id, event_type, occurred_at, cutoff) do
    {revision, status, reason} =
      case address_before(endpoint.id, cutoff) do
        {:ok, revision} -> {revision, :pending, nil}
        {:error, reason} -> {"unavailable", :suppressed, Atom.to_string(reason)}
      end

    Engine.submit(__MODULE__, %{
      resource_id: run_id,
      destination_type: @destination_type,
      destination_id: endpoint.id,
      destination_revision: revision,
      destination_label: "webhook",
      purpose: event_type,
      correlation_id: run_id,
      message_at: DateTime.truncate(occurred_at, :second),
      status: status,
      last_reason: reason,
      max_attempts: @max_attempts,
      retry_snapshot: %{"initial_seconds" => 30, "cap_seconds" => 900}
    })
  end

  defp address_before(id, cutoff) do
    with {:ok, _url, secret_id, version, assignment, effective_at} <- resolve_address(id),
         false <- DateTime.after?(effective_at, cutoff) do
      {:ok, revision(secret_id, version, assignment)}
    else
      true -> {:error, :destination_changed}
      {:error, _} = error -> error
    end
  end

  @impl true
  def lock_resource(delivery) do
    {:ok,
     Repo.one(from e in Endpoint, where: e.id == ^delivery.destination_id, lock: "FOR UPDATE")}
  end

  @impl true
  def eligible(delivery, %Endpoint{enabled: true} = endpoint, _now) do
    with :ok <- active_actor(delivery),
         true <- delivery.purpose in endpoint.events,
         true <-
           Repo.exists?(
             from i in Instance,
               where: i.id == ^endpoint.application_instance_id and i.status != :archived
           ),
         {:ok, _} <- current_address(delivery) do
      {:ok, endpoint}
    else
      {:error, _} = error -> error
      _ -> {:error, :source_inactive}
    end
  end

  def eligible(_delivery, _endpoint, _now), do: {:error, :endpoint_inactive}

  @impl true
  def prepare(delivery) do
    endpoint = Endpoints.get_by_id(delivery.destination_id)

    with {:ok, _} <- eligible(delivery, endpoint, Engine.now()),
         {:ok, %{"secret" => key}, _} when is_binary(key) <-
           Secrets.resolve_for_use(@destination_type, endpoint.id, "signing_secret"),
         {:ok, url} <- current_address(delivery) do
      payload = %{
        event: delivery.purpose,
        delivery_id: delivery.id,
        operation_run_id: delivery.correlation_id,
        timestamp: DateTime.to_iso8601(delivery.message_at, :extended)
      }

      {:ok, {:signed_http, url, payload, key, [{"x-contexla-event", delivery.purpose}]}}
    else
      {:error, reason}
      when reason in [
             :destination_changed,
             :source_inactive,
             :endpoint_inactive,
             :unauthorized_actor
           ] ->
        {:error, reason}

      _ ->
        {:permanent_failure, :invalid_credentials}
    end
  end

  @impl true
  def accepted_marker(_delivery), do: nil

  @impl true
  def after_accept(_delivery, _attempt, _now), do: :ok

  @impl true
  def redelivery_options(actor, delivery, endpoint, now) do
    with {:ok, %{role: role} = actor} when role in [:admin, :operator] <-
           Identity.refresh_user_context(actor),
         {:ok, _} <- eligible(%{delivery | manual_actor_id: actor.user.id}, endpoint, now) do
      {:ok, actor, @max_attempts}
    else
      {:error, _} = error -> error
      _ -> {:error, :unauthorized}
    end
  end

  defp active_actor(%{manual_actor_id: nil, cycle: 1}), do: :ok
  defp active_actor(%{manual_actor_id: nil}), do: {:error, :unauthorized_actor}

  defp active_actor(%{manual_actor_id: id}) do
    case Repo.get(User, id) do
      %User{role: role, deactivated_at: nil} when role in [:admin, :operator] -> :ok
      _ -> {:error, :unauthorized_actor}
    end
  end

  defp current_address(delivery) do
    with {:ok, url, id, version, assignment, _effective_at} <-
           resolve_address(delivery.destination_id),
         true <- revision(id, version, assignment) == delivery.destination_revision do
      {:ok, url}
    else
      false -> {:error, :destination_changed}
      _ -> {:error, :invalid_credentials}
    end
  end

  defp resolve_address(endpoint_id) do
    case Secrets.resolve_slot_revision(@destination_type, endpoint_id, "url") do
      {:ok, %{"url" => url}, id, version, assignment, effective_at}
      when is_binary(url) and url != "" ->
        {:ok, url, id, version, assignment, effective_at}

      _ ->
        {:error, :invalid_credentials}
    end
  end

  defp revision(id, version, assignment), do: "#{id}:#{version}:#{assignment}"

  def authorize_endpoint(context, instance_id, endpoint_id) do
    with {:ok, actor} <- Identity.refresh_user_context(context),
         {:ok, instance_id} <- Ecto.UUID.cast(instance_id),
         {:ok, _} <- Applications.fetch_stored_instance(actor, instance_id),
         {:ok, endpoint_id} <- Ecto.UUID.cast(endpoint_id),
         %Endpoint{} = endpoint <- Endpoints.get_by(endpoint_id, instance_id) do
      {:ok, actor, endpoint}
    else
      _ -> {:error, :not_found}
    end
  end

  def list(context, instance_id, endpoint_id, opts) do
    with {:ok, _actor, endpoint} <- authorize_endpoint(context, instance_id, endpoint_id),
         do: History.deliveries(for_endpoint(endpoint.id), opts, :recent)
  end

  def attempts(context, instance_id, endpoint_id, id, opts) do
    with {:ok, _actor, _delivery} <- authorized_delivery(context, instance_id, endpoint_id, id),
         do: History.attempts(id, opts)
  end

  def redeliver(context, instance_id, endpoint_id, id) do
    with {:ok, actor, delivery} <- authorized_delivery(context, instance_id, endpoint_id, id),
         do: Engine.redeliver(__MODULE__, actor, delivery.id, Engine.now())
  end

  defp authorized_delivery(context, instance_id, endpoint_id, id) do
    with {:ok, actor, endpoint} <- authorize_endpoint(context, instance_id, endpoint_id),
         {:ok, uuid} <- Ecto.UUID.cast(id),
         %Record{} = delivery <- Repo.get(for_endpoint(endpoint.id), uuid) do
      {:ok, actor, delivery}
    else
      _ -> {:error, :not_found}
    end
  end

  defp for_endpoint(id) do
    from d in Record.for_resource(@resource_type),
      where: d.destination_type == @destination_type and d.destination_id == ^id
  end

  def prune(days, now) do
    cutoff = DateTime.add(now, -days * 86_400, :second)
    History.prune_terminal(Record.for_resource(@resource_type), cutoff)
  end
end
