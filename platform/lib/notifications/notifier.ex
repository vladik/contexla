defmodule Contexla.Platform.Notifications.Notifier do
  import Swoosh.Email

  alias Contexla.Platform.Mailer
  alias Contexla.Platform.System

  def deliver("email", address, subject, body, metadata) do
    email =
      new()
      |> to(address)
      |> from({"Contexla", from_address()})
      |> subject(subject)
      |> text_body(body)
      |> header("X-Metadata", Jason.encode!(metadata))

    case Mailer.deliver(email) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, inspect(reason)}
    end
  end

  def deliver("webhook_url", url, _subject, body, metadata) do
    payload = Jason.encode!(%{body: body, metadata: metadata})

    case Finch.build(:post, url, [{"content-type", "application/json"}], payload)
         |> Finch.request(Contexla.Platform.Finch) do
      {:ok, %{status: status}} when status in 200..299 -> :ok
      {:ok, %{status: status}} -> {:error, "HTTP #{status}"}
      {:error, reason} -> {:error, inspect(reason)}
    end
  end

  def deliver(channel, _address, _subject, _body, _metadata),
    do: {:error, "unknown channel: #{channel}"}

  defp from_address do
    System.get_setting("notification_from_email") || "noreply@example.com"
  end
end
