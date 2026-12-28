defmodule Contexla.Platform.Notifications.DeliveryWorker do
  use Contexla.Platform.Execution.Worker, queue: :default, max_attempts: 3

  require Logger

  alias Contexla.Platform.{Secrets}
  alias Contexla.Platform.Notifications.{Notifier, Recipient, Recipients}

  @impl true
  def perform(%Job{
        args: %{
          "recipient_id" => recipient_id,
          "subject" => subject,
          "body" => body,
          "metadata" => metadata
        }
      }) do
    case Recipients.get_by_id(recipient_id) do
      nil ->
        :ok

      %Recipient{channel: channel, address: col_address} = recipient ->
        with {:ok, raw_hex} <- resolve_signing_secret(recipient.id, channel),
             {:ok, effective_address} <-
               resolve_delivery_address(recipient.id, channel, col_address) do
          case Notifier.deliver(channel, effective_address, subject, body, metadata, raw_hex) do
            :ok ->
              :ok

            {:error, reason} ->
              Logger.error("notification delivery failed",
                recipient_id: recipient.id,
                channel: channel,
                reason: reason
              )

              {:error, reason}
          end
        else
          {:error, reason} ->
            Logger.error("notification credential resolution failed",
              recipient_id: recipient.id,
              channel: channel,
              reason: inspect(reason)
            )

            {:error, {:credential_resolution_failed, reason}}
        end
    end
  end

  defp resolve_signing_secret(recipient_id, channel) do
    case Secrets.resolve_for_use("notification_recipient", recipient_id, "signing_secret") do
      {:ok, %{"secret" => raw_hex}, _} when is_binary(raw_hex) and raw_hex != "" ->
        {:ok, raw_hex}

      {:ok, _, _} ->
        {:error, :malformed_signing_secret}

      {:error, :not_found} when channel == "webhook_url" ->
        # webhook_url recipients always have signing configured; not_found = missing credential
        {:error, :signing_secret_not_configured}

      {:error, :not_found} ->
        {:ok, nil}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp resolve_delivery_address(recipient_id, "webhook_url", _fallback_address) do
    case Secrets.resolve_for_use("notification_recipient", recipient_id, "address") do
      {:ok, %{"url" => url}, _} when is_binary(url) and url != "" ->
        {:ok, url}

      {:ok, _, _} ->
        {:error, :malformed_address_secret}

      {:error, :not_found} ->
        {:error, :delivery_url_not_configured}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp resolve_delivery_address(_recipient_id, _channel, address), do: {:ok, address}
end
