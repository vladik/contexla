defmodule Contexla.Platform.Notifications.Notifier do
  require Logger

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

  def deliver("webhook_url", url, subject, body, metadata) do
    payload = Jason.encode!(%{subject: subject, body: body, metadata: metadata})
    headers = [{"content-type", "application/json"}] ++ signature_headers(payload)

    case Finch.build(:post, url, headers, payload)
         |> Finch.request(Contexla.Platform.Finch) do
      {:ok, %{status: status}} when status in 200..299 -> :ok
      {:ok, %{status: status}} -> {:error, "HTTP #{status}"}
      {:error, reason} -> {:error, inspect(reason)}
    end
  end

  def deliver(channel, _address, _subject, _body, _metadata),
    do: {:error, "unknown channel: #{channel}"}

  defp signature_headers(payload) do
    case System.get_setting("notification_webhook_secret") do
      nil ->
        []

      secret ->
        sig = :crypto.mac(:hmac, :sha256, secret, payload) |> Base.encode16(case: :lower)
        [{"x-contexla-signature", "sha256=#{sig}"}]
    end
  end

  defp from_address do
    case System.get_setting("notification_from_email") do
      nil ->
        Logger.warning("notification_from_email platform setting not configured")
        "noreply@example.com"

      address ->
        address
    end
  end
end
