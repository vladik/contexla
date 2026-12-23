defmodule Contexla.Platform.Webhooks do
  @moduledoc """
  Outbound event webhook delivery for Application Instances.

  Users configure per-instance endpoints that receive signed HTTP POST requests
  when platform events fire. Each delivery is tracked and retried independently
  via an Oban worker. Deliveries can also be re-enqueued manually via `redeliver/1`.

  ## Supported events

  - `operation.completed` — fired when an operation run succeeds
  - `operation.failed` — fired when an operation run fails (all retries exhausted)

  ## Payload signing

  Every delivery includes an `x-contexla-signature: sha256=<hmac>` header signed
  with the endpoint's per-endpoint secret. Recipients verify by recomputing the
  HMAC-SHA256 over the raw request body with the shared secret.
  """

  alias Contexla.Platform.Background.Queue
  alias Contexla.Platform.Webhooks.{Deliveries, DeliveryWorker, Endpoint, Endpoints}

  @supported_events ~w(operation.completed operation.failed)

  def supported_events, do: @supported_events

  def list_endpoints(instance_id), do: Endpoints.list_for_instance(instance_id)

  @doc """
  Creates a new webhook endpoint.

  Generates a 32-byte signing secret. Returns `{:ok, raw_secret, endpoint}` where
  `raw_secret` is a hex string shown to the user exactly once.
  """
  def create_endpoint(instance_id, attrs) do
    raw_bytes = :crypto.strong_rand_bytes(32)
    raw_secret = Base.encode16(raw_bytes, case: :lower)
    prefix = String.slice(raw_secret, 0, 8)

    full_attrs =
      Map.merge(attrs, %{
        "application_instance_id" => instance_id,
        "signing_secret" => %{"secret" => raw_secret},
        "signing_prefix" => prefix
      })

    case Endpoints.insert(full_attrs) do
      {:ok, endpoint} -> {:ok, raw_secret, endpoint}
      {:error, reason} -> {:error, reason}
    end
  end

  def update_endpoint(%Endpoint{} = endpoint, attrs), do: Endpoints.update(endpoint, attrs)

  def delete_endpoint(id, instance_id) do
    case Endpoints.get_by(id, instance_id) do
      nil -> {:error, :not_found}
      endpoint -> Endpoints.delete(endpoint)
    end
  end

  def toggle_endpoint(id, instance_id, enabled) when is_boolean(enabled) do
    case Endpoints.get_by(id, instance_id) do
      nil -> {:error, :not_found}
      endpoint -> Endpoints.update(endpoint, %{"enabled" => enabled})
    end
  end

  def list_deliveries(endpoint_id, limit \\ 50), do: Deliveries.list_for_endpoint(endpoint_id, limit)

  @doc """
  Dispatches an event to all enabled endpoints on an instance that subscribe to it.

  Creates a delivery record per endpoint and enqueues a DeliveryWorker for each.
  """
  def dispatch_event(instance_id, event_type, payload) when event_type in @supported_events do
    endpoints =
      Endpoints.list_enabled_for_instance(instance_id)
      |> Enum.filter(&(event_type in (&1.events || [])))

    Enum.each(endpoints, fn endpoint ->
      delivery_attrs = %{
        endpoint_id: endpoint.id,
        event_type: event_type,
        operation_run_id: Map.get(payload, :run_id)
      }

      case Deliveries.insert(delivery_attrs) do
        {:ok, delivery} ->
          DeliveryWorker.new(%{delivery_id: delivery.id}) |> Queue.enqueue()

        _ ->
          :ok
      end
    end)

    :ok
  end

  def dispatch_event(_instance_id, _event_type, _payload), do: :ok

  @doc "Re-enqueues a delivery for immediate re-attempt."
  def redeliver(delivery_id) do
    case Deliveries.get_by_id(delivery_id) do
      nil ->
        {:error, :not_found}

      delivery ->
        new_attrs = %{
          endpoint_id: delivery.endpoint_id,
          event_type: delivery.event_type,
          operation_run_id: delivery.operation_run_id
        }

        case Deliveries.insert(new_attrs) do
          {:ok, new_del} ->
            DeliveryWorker.new(%{delivery_id: new_del.id}) |> Queue.enqueue()
            {:ok, new_del}

          err ->
            err
        end
    end
  end
end
