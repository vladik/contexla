defmodule Contexla.Platform.Notifications.DeliveryWorker do
  use Contexla.Platform.Background.Worker, queue: :default, max_attempts: 3

  require Logger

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
        signing_secret = recipient.signing_secret && recipient.signing_secret["secret"]

        case Notifier.deliver(channel, address, subject, body, metadata, signing_secret) do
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
    end
  end
end
