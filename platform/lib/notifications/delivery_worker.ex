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
      nil ->
        :ok

      %Recipient{channel: "email", address: address} ->
        Notifier.deliver(address, subject, body)

      %Recipient{channel: "webhook_url", address: url} ->
        payload = Jason.encode!(%{subject: subject, body: body, metadata: metadata})

        case Finch.build(:post, url, [{"content-type", "application/json"}], payload)
             |> Finch.request(Contexla.Platform.Finch) do
          {:ok, %{status: status}} when status in 200..299 -> :ok
          {:ok, %{status: status}} -> {:error, "HTTP #{status}"}
          {:error, reason} -> {:error, inspect(reason)}
        end

      %Recipient{channel: channel} ->
        {:error, "unknown channel: #{channel}"}
    end
  end
end
