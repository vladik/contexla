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

      %Recipient{channel: channel, address: address} = recipient ->
        case resolve_signing_secret(recipient.id) do
          {:ok, raw_hex} ->
            case Notifier.deliver(channel, address, subject, body, metadata, raw_hex) do
              :ok ->
                :ok

              {:error, reason} ->
                Logger.error("notification delivery failed",
                  recipient_id: recipient.id,
                  channel: channel,
                  address: address,
                  reason: reason
                )

                {:error, reason}
            end

          {:error, reason} ->
            Logger.error("notification signing_secret resolution failed",
              recipient_id: recipient.id,
              reason: reason
            )

            {:error, {:credential_resolution_failed, reason}}
        end
    end
  end

  defp resolve_signing_secret(recipient_id) do
    case Secrets.resolve_for_use("notification_recipient", recipient_id, "signing_secret") do
      {:ok, %{"secret" => raw_hex}, _} -> {:ok, raw_hex}
      {:error, :not_found} -> {:ok, nil}
      {:error, reason} -> {:error, reason}
    end
  end
end
