defmodule Contexla.Platform.Notifications.DeliveryWorker do
  use Contexla.Platform.Background.Worker, queue: :default, max_attempts: 3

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
      nil -> :ok
      %Recipient{channel: channel, address: address} -> Notifier.deliver(channel, address, subject, body, metadata)
    end
  end
end
