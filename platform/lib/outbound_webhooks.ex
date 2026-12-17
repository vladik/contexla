defmodule Contexla.Platform.OutboundWebhooks do
  import Ecto.Query

  alias Contexla.Platform.Background.Queue
  alias Contexla.Platform.OutboundWebhooks.{Delivery, DeliveryWorker, Endpoint}
  alias Contexla.Platform.Repo

  @supported_events ~w(operation.completed operation.failed)

  def supported_events, do: @supported_events

  def list_endpoints(instance_id) do
    Endpoint
    |> where([e], e.application_instance_id == ^instance_id)
    |> order_by([e], asc: e.inserted_at)
    |> Repo.all()
  end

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

    changeset = %Endpoint{} |> Endpoint.changeset(full_attrs)

    case Repo.insert(changeset) do
      {:ok, endpoint} -> {:ok, raw_secret, endpoint}
      {:error, reason} -> {:error, reason}
    end
  end

  def update_endpoint(%Endpoint{} = endpoint, attrs) do
    endpoint |> Endpoint.changeset(attrs) |> Repo.update()
  end

  def delete_endpoint(id, instance_id) do
    case Repo.get_by(Endpoint, id: id, application_instance_id: instance_id) do
      nil -> {:error, :not_found}
      endpoint -> Repo.delete(endpoint)
    end
  end

  def toggle_endpoint(id, instance_id, enabled) when is_boolean(enabled) do
    case Repo.get_by(Endpoint, id: id, application_instance_id: instance_id) do
      nil -> {:error, :not_found}
      endpoint -> endpoint |> Endpoint.changeset(%{"enabled" => enabled}) |> Repo.update()
    end
  end

  def list_deliveries(endpoint_id, limit \\ 50) do
    Delivery
    |> where([d], d.endpoint_id == ^endpoint_id)
    |> order_by([d], desc: d.inserted_at)
    |> limit(^limit)
    |> Repo.all()
  end

  @doc """
  Dispatches an event to all enabled endpoints on an instance that subscribe to it.

  Creates a delivery record per endpoint and enqueues a DeliveryWorker for each.
  """
  def dispatch_event(instance_id, event_type, payload) when event_type in @supported_events do
    endpoints =
      Endpoint
      |> where([e], e.application_instance_id == ^instance_id and e.enabled == true)
      |> Repo.all()
      |> Enum.filter(&(event_type in (&1.events || [])))

    Enum.each(endpoints, fn endpoint ->
      delivery_attrs = %{
        endpoint_id: endpoint.id,
        event_type: event_type,
        operation_run_id: Map.get(payload, :run_id)
      }

      case %Delivery{} |> Delivery.changeset(delivery_attrs) |> Repo.insert() do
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
    case Repo.get(Delivery, delivery_id) do
      nil ->
        {:error, :not_found}

      delivery ->
        new_delivery =
          %Delivery{}
          |> Delivery.changeset(%{
            endpoint_id: delivery.endpoint_id,
            event_type: delivery.event_type,
            operation_run_id: delivery.operation_run_id
          })

        case Repo.insert(new_delivery) do
          {:ok, new_del} ->
            DeliveryWorker.new(%{delivery_id: new_del.id}) |> Queue.enqueue()
            {:ok, new_del}

          err ->
            err
        end
    end
  end
end
