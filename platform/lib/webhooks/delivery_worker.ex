defmodule Contexla.Platform.Webhooks.DeliveryWorker do
  use Contexla.Platform.Execution.Worker, queue: :default, max_attempts: 5

  require Logger

  alias Contexla.Platform.{Secrets}
  alias Contexla.Platform.Webhooks.{Deliveries, Endpoints}

  @impl true
  def perform(%Job{args: %{"delivery_id" => delivery_id}}) do
    delivery = Deliveries.get_by_id(delivery_id)
    endpoint = delivery && Endpoints.get_by_id(delivery.endpoint_id)

    cond do
      is_nil(delivery) or is_nil(endpoint) ->
        :ok

      not endpoint.enabled ->
        mark_delivery(delivery, "failed", nil, "endpoint disabled")
        :ok

      true ->
        attempt_delivery(delivery, endpoint)
    end
  end

  defp attempt_delivery(delivery, endpoint) do
    with {:ok, raw_hex} <- resolve_signing_secret(endpoint.id),
         {:ok, key} <- decode_key(raw_hex),
         {:ok, url} <- resolve_delivery_url(endpoint.id, endpoint.url) do
      payload = build_payload(delivery)
      body = Jason.encode!(payload)
      signature = :crypto.mac(:hmac, :sha256, key, body) |> Base.encode16(case: :lower)

      headers = [
        {"content-type", "application/json"},
        {"x-contexla-signature", "sha256=#{signature}"},
        {"x-contexla-event", delivery.event_type}
      ]

      now = DateTime.utc_now(:second)
      attempts = (delivery.attempt_count || 0) + 1

      result =
        Finch.build(:post, url, headers, body)
        |> Finch.request(Contexla.Platform.Finch, receive_timeout: 10_000)

      case result do
        {:ok, %{status: status}} when status in 200..299 ->
          mark_delivery(delivery, "delivered", status, nil, now, attempts)
          :ok

        {:ok, %{status: status}} ->
          mark_delivery(delivery, "failed", status, "HTTP #{status}", now, attempts)
          {:error, "HTTP #{status}"}

        {:error, reason} ->
          msg = inspect(reason)
          mark_delivery(delivery, "failed", nil, msg, now, attempts)
          {:error, msg}
      end
    else
      {:error, reason} ->
        Logger.error("webhook delivery credential error",
          delivery_id: delivery.id,
          endpoint_id: endpoint.id,
          reason: inspect(reason)
        )

        mark_delivery(delivery, "failed", nil, "credential error: #{inspect(reason)}")
        :ok
    end
  end

  defp resolve_signing_secret(endpoint_id) do
    case Secrets.resolve_for_use("webhook_endpoint", endpoint_id, "signing_secret") do
      {:ok, %{"secret" => raw_hex}, _} when is_binary(raw_hex) and raw_hex != "" ->
        {:ok, raw_hex}

      {:ok, _, _} ->
        {:error, :malformed_signing_secret}

      {:error, :not_found} ->
        {:error, :signing_secret_not_configured}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp resolve_delivery_url(endpoint_id, fallback_url) do
    case Secrets.resolve_for_use("webhook_endpoint", endpoint_id, "url") do
      {:ok, %{"url" => url}, _} when is_binary(url) and url != "" ->
        {:ok, url}

      {:ok, _, _} ->
        {:error, :malformed_url_secret}

      {:error, :not_found} when is_binary(fallback_url) and fallback_url != "" ->
        {:ok, fallback_url}

      {:error, :not_found} ->
        {:error, :delivery_url_not_configured}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp decode_key(raw_hex) do
    case Base.decode16(raw_hex, case: :lower) do
      {:ok, key} -> {:ok, key}
      :error -> {:error, :invalid_signing_key}
    end
  end

  defp build_payload(delivery) do
    %{
      event: delivery.event_type,
      delivery_id: delivery.id,
      operation_run_id: delivery.operation_run_id,
      timestamp: DateTime.utc_now(:second) |> DateTime.to_iso8601()
    }
  end

  defp mark_delivery(
         delivery,
         status,
         response_status,
         error,
         attempted_at \\ nil,
         attempts \\ nil
       ) do
    Deliveries.update(delivery, %{
      status: status,
      response_status: response_status,
      error: error,
      attempted_at: attempted_at || DateTime.utc_now(:second),
      attempt_count: attempts || (delivery.attempt_count || 0) + 1
    })
  end
end
