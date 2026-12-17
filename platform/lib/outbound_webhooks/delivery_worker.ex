defmodule Contexla.Platform.OutboundWebhooks.DeliveryWorker do
  use Contexla.Platform.Background.Worker, queue: :default, max_attempts: 5

  alias Contexla.Platform.OutboundWebhooks.{Delivery, Endpoint}
  alias Contexla.Platform.Repo

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"delivery_id" => delivery_id}}) do
    delivery = Repo.get(Delivery, delivery_id)
    endpoint = delivery && Repo.get(Endpoint, delivery.endpoint_id)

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
    raw_secret = endpoint.signing_secret["secret"]
    payload = build_payload(delivery)
    body = Jason.encode!(payload)

    with {:ok, key} <- decode_signing_key(raw_secret) do
      signature = :crypto.mac(:hmac, :sha256, key, body) |> Base.encode16(case: :lower)

      headers = [
        {"content-type", "application/json"},
        {"x-contexla-signature", "sha256=#{signature}"},
        {"x-contexla-event", delivery.event_type}
      ]

      now = DateTime.utc_now(:second)
      attempts = (delivery.attempt_count || 0) + 1

      result =
        Finch.build(:post, endpoint.url, headers, body)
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
      {:error, :invalid_signing_secret} ->
        mark_delivery(delivery, "failed", nil, "signing secret unavailable")
        :ok
    end
  end

  defp decode_signing_key(nil), do: {:error, :invalid_signing_secret}

  defp decode_signing_key(raw) do
    {:ok, Base.decode16!(raw, case: :lower)}
  rescue
    ArgumentError -> {:error, :invalid_signing_secret}
  end

  defp build_payload(delivery) do
    %{
      event: delivery.event_type,
      delivery_id: delivery.id,
      operation_run_id: delivery.operation_run_id,
      timestamp: DateTime.utc_now(:second) |> DateTime.to_iso8601()
    }
  end

  defp mark_delivery(delivery, status, response_status, error, attempted_at \\ nil, attempts \\ nil) do
    delivery
    |> Delivery.changeset(%{
      status: status,
      response_status: response_status,
      error: error,
      attempted_at: attempted_at || DateTime.utc_now(:second),
      attempt_count: attempts || (delivery.attempt_count || 0) + 1
    })
    |> Repo.update()
  end
end
