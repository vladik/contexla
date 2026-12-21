defmodule Contexla.Platform.Notifications.DeliveryWorker do
  use Contexla.Platform.Background.Worker, queue: :default, max_attempts: 3

  alias Contexla.Platform.Mailer
  alias Contexla.Platform.Notifications.{Recipient, Recipients}
  alias Contexla.Platform.System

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
        email =
          Swoosh.Email.new()
          |> Swoosh.Email.to(address)
          |> Swoosh.Email.from({"Contexla", from_address()})
          |> Swoosh.Email.subject(subject)
          |> Swoosh.Email.text_body(body)

        case Mailer.deliver(email) do
          {:ok, _} -> :ok
          {:error, reason} -> {:error, inspect(reason)}
        end

      %Recipient{channel: "webhook_url", address: url} ->
        payload = Jason.encode!(%{subject: subject, body: body, metadata: metadata})

        case Finch.build(:post, url, [{"content-type", "application/json"}], payload)
             |> Finch.request(Contexla.Platform.Finch) do
          {:ok, %{status: status}} when status in 200..299 -> :ok
          {:ok, %{status: status}} -> {:error, "HTTP #{status}"}
          {:error, reason} -> {:error, inspect(reason)}
        end

      _ ->
        :ok
    end
  end

  defp from_address do
    System.get_setting("notification_from_email") || "noreply@example.com"
  end
end
