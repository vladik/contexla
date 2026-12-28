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

  alias Contexla.Platform.{Repo, Secrets}
  alias Contexla.Platform.Execution.Queue
  alias Contexla.Platform.Identity.UserContext

  alias Contexla.Platform.Webhooks.{
    Deliveries,
    DeliveryWorker,
    DispatchWorker,
    Endpoint,
    Endpoints
  }

  @supported_events ~w(operation.completed operation.failed)

  def supported_events, do: @supported_events

  def list_endpoints(instance_id), do: Endpoints.list_for_instance(instance_id)

  @doc """
  Creates a new webhook endpoint.

  Generates a 32-byte signing secret. Stores both the signing secret and the
  endpoint URL in the Secrets domain. Returns `{:ok, raw_secret, endpoint}` where
  `raw_secret` is a hex string shown to the user exactly once.
  """
  def create_endpoint(%UserContext{} = ctx, instance_id, attrs) do
    raw_bytes = :crypto.strong_rand_bytes(32)
    raw_secret = Base.encode16(raw_bytes, case: :lower)
    prefix = String.slice(raw_secret, 0, 8)
    url = attrs["url"]

    # Strip url and signing_secret from caller-supplied attrs: both are stored
    # exclusively in Secrets and are not schema fields. The signing_prefix (first
    # 8 chars of the raw secret) is stored for display and log correlation.
    full_attrs =
      attrs
      |> Map.drop(["url", "signing_secret"])
      |> Map.merge(%{
        "application_instance_id" => instance_id,
        "signing_prefix" => prefix
      })

    result =
      Repo.transaction(fn ->
        endpoint =
          case Endpoints.insert(full_attrs) do
            {:ok, e} -> e
            {:error, cs} -> Repo.rollback({:endpoint_insert_failed, cs})
          end

        signing_meta =
          case Secrets.create(ctx, %{name: "webhook-endpoint-#{endpoint.id}-signing"}, %{
                 "secret" => raw_secret
               }) do
            {:ok, m} -> m
            {:error, reason} -> Repo.rollback({:signing_create_failed, reason})
          end

        case Secrets.assign(
               ctx,
               signing_meta.id,
               "webhook_endpoint",
               endpoint.id,
               "signing_secret"
             ) do
          {:ok, _} -> :ok
          {:error, reason} -> Repo.rollback({:signing_assign_failed, reason})
        end

        if is_binary(url) and url != "" do
          url_meta =
            case Secrets.create(ctx, %{name: "webhook-endpoint-#{endpoint.id}-url"}, %{
                   "url" => url
                 }) do
              {:ok, m} -> m
              {:error, reason} -> Repo.rollback({:url_create_failed, reason})
            end

          case Secrets.assign(ctx, url_meta.id, "webhook_endpoint", endpoint.id, "url") do
            {:ok, _} -> :ok
            {:error, reason} -> Repo.rollback({:url_assign_failed, reason})
          end
        end

        {raw_secret, endpoint}
      end)

    case result do
      {:ok, {raw_secret, endpoint}} -> {:ok, raw_secret, endpoint}
      {:error, {:endpoint_insert_failed, cs}} -> {:error, cs}
      {:error, _} = err -> err
    end
  end

  def update_endpoint(%Endpoint{} = endpoint, attrs), do: Endpoints.update(endpoint, attrs)

  def delete_endpoint(id, instance_id) do
    case Endpoints.get_by(id, instance_id) do
      nil ->
        {:error, :not_found}

      endpoint ->
        Repo.transaction(fn ->
          deleted =
            case Endpoints.delete(endpoint) do
              {:ok, d} -> d
              {:error, cs} -> Repo.rollback(cs)
            end

          case Secrets.unassign_resource("webhook_endpoint", id) do
            :ok -> deleted
            {:error, reason} -> Repo.rollback({:secrets_cleanup_failed, reason})
          end
        end)
        |> case do
          {:ok, deleted} -> {:ok, deleted}
          {:error, {:secrets_cleanup_failed, reason}} -> {:error, reason}
          {:error, _} = err -> err
        end
    end
  end

  def toggle_endpoint(id, instance_id, enabled) when is_boolean(enabled) do
    case Endpoints.get_by(id, instance_id) do
      nil -> {:error, :not_found}
      endpoint -> Endpoints.update(endpoint, %{"enabled" => enabled})
    end
  end

  def list_deliveries(endpoint_id, limit \\ 50),
    do: Deliveries.list_for_endpoint(endpoint_id, limit)

  @doc """
  Dispatches an event to all enabled endpoints on an instance that subscribe to it.

  Enqueues a single `DispatchWorker` job that fans out to per-endpoint
  `DeliveryWorker` jobs. This keeps the caller path to one DB insert
  regardless of how many endpoints are configured.
  """
  def dispatch_event(instance_id, event_type, payload) when event_type in @supported_events do
    DispatchWorker.new(%{
      instance_id: instance_id,
      event_type: event_type,
      run_id: Map.get(payload, :run_id)
    })
    |> Queue.enqueue()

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
