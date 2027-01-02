defmodule Contexla.Platform.Notifications.Notifier do
  require Logger

  import Swoosh.Email

  alias Contexla.Platform.Mailer
  alias Contexla.Platform.System

  def deliver_durable(channel, address, content, secret, id) do
    case channel do
      "email" -> send_email(address, content, id)
      "webhook_url" -> send_webhook(address, content, secret, id)
    end
  rescue
    _ -> {:uncertain, :transport_exception, nil}
  catch
    :exit, _ -> {:uncertain, :transport_exit, nil}
  end

  defp send_email(address, content, id) do
    email =
      new()
      |> to(address)
      |> from({"Contexla", from_address()})
      |> subject(content["subject"])
      |> text_body(content["body"])
      |> header("X-Contexla-Delivery-Id", id)
      |> header("X-Metadata", Jason.encode!(content["metadata"] || %{}))

    email = if content["html"], do: html_body(email, safe_html(content["html"])), else: email

    case Mailer.deliver(email) do
      {:ok, _} ->
        {:accepted, nil, nil}

      {:error, reason} when reason in [:timeout, :closed] ->
        {:uncertain, :mail_connection, nil}

      {:error, reason} when reason in [:econnrefused, :enetunreach] ->
        {:transient_failure, :mail_unavailable, nil}

      {:error, {:retries_exceeded, {:temporary_failure, _, _}}} ->
        {:transient_failure, :mail_temporary_failure, nil}

      {:error, {:retries_exceeded, {:network_failure, _, _}}} ->
        {:uncertain, :mail_connection, nil}

      {:error, _} ->
        {:permanent_failure, :mail_rejected, nil}
    end
  end

  defp safe_html(text) do
    escaped = text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

    Regex.replace(~r/&lt;(\/?(?:p|strong|em|ul|ol|li|code|pre|br))&gt;/i, escaped, fn _, tag ->
      "<#{tag}>"
    end)
  end

  defp send_webhook(url, content, secret, id) do
    with {:ok, %URI{scheme: scheme, host: host, userinfo: nil, fragment: nil}}
         when scheme in ["http", "https"] and is_binary(host) <- URI.new(url),
         true <- is_binary(secret),
         payload =
           Jason.encode!(
             Map.take(content, ["subject", "body"])
             |> Map.put("metadata", content["metadata"] || %{})
           ),
         {:ok, signature} <- build_signature_headers(payload, secret) do
      headers = [{"content-type", "application/json"}, {"x-contexla-delivery-id", id} | signature]

      Finch.build(:post, url, headers, payload)
      |> Finch.stream_while(
        Contexla.Platform.Finch,
        nil,
        fn
          {:status, code}, _ -> {:cont, code}
          {:headers, _}, code -> {:halt, code}
          _, code -> {:cont, code}
        end,
        pool_timeout: 2_000,
        receive_timeout: 5_000,
        request_timeout: 8_000
      )
      |> classify_webhook()
    else
      _ -> {:permanent_failure, :invalid_webhook_configuration, nil}
    end
  end

  defp classify_webhook({:ok, status}) when status in 200..299, do: {:accepted, nil, status}

  defp classify_webhook({:ok, status}) when status in [408, 429] or status in 500..599,
    do: {:transient_failure, :webhook_temporary_failure, status}

  defp classify_webhook({:ok, status}), do: {:permanent_failure, :webhook_rejected, status}

  defp classify_webhook({:error, %{reason: reason}})
       when reason in [:econnrefused, :nxdomain, :enetunreach],
       do: {:transient_failure, :webhook_unavailable, nil}

  defp classify_webhook({:error, _}), do: {:uncertain, :webhook_transport_unknown, nil}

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
