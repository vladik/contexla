defmodule Contexla.Platform.Notifications.Notifier do
  require Logger

  import Swoosh.Email

  alias Contexla.Platform.Mailer
  alias Contexla.Platform.System

  def deliver("email", address, subject, body, metadata, _signing_secret) do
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

  def deliver("webhook_url", url, subject, body, metadata, signing_secret) do
    payload = Jason.encode!(%{subject: subject, body: body, metadata: metadata})

    with {:ok, sig_headers} <- build_signature_headers(payload, signing_secret) do
      headers = [{"content-type", "application/json"}] ++ sig_headers

      case Finch.build(:post, url, headers, payload)
           |> Finch.request(Contexla.Platform.Finch) do
        {:ok, %{status: status}} when status in 200..299 -> :ok
        {:ok, %{status: status}} -> {:error, "HTTP #{status}"}
        {:error, reason} -> {:error, inspect(reason)}
      end
    end
  end

  def deliver(channel, _address, _subject, _body, _metadata, _signing_secret),
    do: {:error, "unknown channel: #{channel}"}

  defp build_signature_headers(_payload, nil), do: {:ok, []}

  defp build_signature_headers(payload, raw_hex) do
    case Base.decode16(raw_hex, case: :lower) do
      {:ok, key} ->
        sig = :crypto.mac(:hmac, :sha256, key, payload) |> Base.encode16(case: :lower)
        {:ok, [{"x-contexla-signature", "sha256=#{sig}"}]}

      :error ->
        {:error, :invalid_signing_secret}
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
