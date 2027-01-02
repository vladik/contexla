defmodule Contexla.Platform.Webhooks do
  @moduledoc """
  Outbound event webhook delivery for Application Instances.

  Users configure per-instance endpoints that receive signed HTTP POST requests
  when platform events fire. Each delivery is tracked and retried independently
  via an Oban worker. Deliveries can also be re-enqueued manually via `redeliver/1`.

  ## Supported events

  - `operation.completed` — fired when a command or job Operation succeeds
  - `operation.failed` — fired when a command or job Operation fails

  ## Payload signing

  Every delivery includes an `x-contexla-signature: sha256=<hmac>` header signed
  with the endpoint's per-endpoint secret. Recipients verify by recomputing the
  HMAC-SHA256 over the raw request body with the shared secret.
  """

  alias Contexla.Platform.{Applications, Identity, Repo, Secrets}
  require Logger
  alias Contexla.Platform.Execution.Queue
  alias Contexla.Platform.Identity.UserContext

  alias Contexla.Platform.Webhooks.{
    Deliveries,
    DispatchWorker,
    Endpoints
  }

  @supported_events ~w(operation.completed operation.failed)

  def supported_events, do: @supported_events

  def event_type(:succeeded), do: "operation.completed"
  def event_type(:failed), do: "operation.failed"
  def event_type(_), do: nil

  def list_endpoints(instance_id), do: Endpoints.list_for_instance(instance_id)

  @doc """
  Creates a new webhook endpoint.

  Generates a 32-byte signing secret. Stores both the signing secret and the
  endpoint URL in the Secrets domain. Returns `{:ok, raw_secret, endpoint}` where
  `raw_secret` is a hex string shown to the user exactly once.
  """
  def create_endpoint(%UserContext{} = ctx, instance_id, attrs) do
    with {:ok, %{role: :admin} = actor} <- Identity.refresh_user_context(ctx),
         {:ok, id} <- Ecto.UUID.cast(instance_id),
         {:ok, _} <- Applications.fetch_stored_instance(actor, id),
         :ok <- validate_url(attrs["url"]) do
      insert_endpoint(actor, id, attrs)
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :unauthorized}
    end
  end

  defp validate_url(url) when is_binary(url) and byte_size(url) <= 2_048 do
    case URI.new(url) do
      {:ok, %URI{scheme: scheme, host: host, userinfo: nil, fragment: nil, port: port}}
      when scheme in ["http", "https"] and is_binary(host) and host != "" and port in 1..65_535 ->
        :ok

      _ ->
        {:error, :invalid_webhook_url}
    end
  end

  defp validate_url(_), do: {:error, :invalid_webhook_url}

  defp insert_endpoint(ctx, instance_id, attrs) do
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

  def delete_endpoint(context, id, instance_id) do
    with {:ok, _actor, endpoint} <- Deliveries.authorize_endpoint(context, instance_id, id) do
      Repo.transact(fn ->
        with {:ok, deleted} <- Endpoints.delete(endpoint),
             :ok <- Secrets.unassign_resource("webhook_endpoint", id) do
          {:ok, deleted}
        end
      end)
    end
  end

  def toggle_endpoint(context, id, instance_id, enabled) when is_boolean(enabled) do
    with {:ok, _actor, endpoint} <- Deliveries.authorize_endpoint(context, instance_id, id),
         do: Endpoints.update(endpoint, %{"enabled" => enabled})
  end

  defdelegate list_deliveries(context, instance_id, endpoint_id, opts \\ []),
    to: Deliveries,
    as: :list

  defdelegate list_delivery_attempts(context, instance_id, endpoint_id, id, opts \\ []),
    to: Deliveries,
    as: :attempts

  defdelegate redeliver(context, instance_id, endpoint_id, id), to: Deliveries

  @doc "Queues fan-out after the originating Operation has committed its outcome."
  def dispatch_event(instance_id, event_type, %{run_id: run_id})
      when event_type in @supported_events do
    result =
      Repo.transact(fn ->
        accepted_at = Contexla.Platform.Delivery.Engine.now() |> DateTime.to_iso8601()

        DispatchWorker.new(%{
          instance_id: instance_id,
          event_type: event_type,
          run_id: run_id,
          accepted_at: accepted_at
        })
        |> Queue.enqueue()
      end)

    case result do
      {:ok, _job} -> :ok
      {:error, _} -> queue_failed()
    end
  rescue
    _ in [Ecto.ConstraintError, Postgrex.Error, DBConnection.ConnectionError] -> queue_failed()
  end

  def dispatch_event(_instance_id, _event_type, _payload), do: {:error, :invalid_webhook_event}

  defp queue_failed do
    Logger.warning("outbound webhook event could not be queued")
    {:error, :webhook_event_not_queued}
  end
end
