defmodule Contexla.Connectors.Webhook.Package do
  @moduledoc "Receives inbound webhook events. Verifies HMAC-SHA256 signatures and optionally rejects replayed requests."

  @behaviour Contexla.Connectors.Sdk.Connector
  @behaviour Contexla.Connectors.Sdk.Http.Webhook
  use Contexla.Connectors.Sdk.ConnectorManifest

  alias Contexla.Connectors.Sdk.Http.Fields, as: Settings

  @default_replay_window_seconds 300

  @impl true
  def label, do: "Webhook"

  @impl true
  def capabilities, do: [:receive]

  @impl true
  def settings_fields, do: Settings.signing_secret()

  @impl true
  def validate_webhook(connection, %{body: body, headers: headers}) do
    case (connection.credentials || %{})["signing_secret"] do
      secret when secret in [nil, ""] ->
        :ok

      secret ->
        expected = :crypto.mac(:hmac, :sha256, secret, body) |> Base.encode16(case: :lower)

        case extract_signature(headers) do
          nil ->
            {:error, :missing_signature}

          signature ->
            if secure_compare(expected, signature),
              do: check_replay(connection, headers),
              else: {:error, :invalid_signature}
        end
    end
  end

  @impl true
  def test_connection(_connection), do: :ok

  # ── Replay attack prevention ────────────────────────────────────────────────

  defp check_replay(connection, headers) do
    window = parse_int((connection.settings || %{})["replay_window_seconds"])

    cond do
      window == 0 ->
        :ok

      true ->
        effective_window = window || @default_replay_window_seconds

        case extract_timestamp(headers) do
          nil -> :ok
          ts -> verify_age(ts, effective_window)
        end
    end
  end

  defp verify_age(timestamp, window) do
    age = System.os_time(:second) - timestamp
    if age >= -30 and age <= window, do: :ok, else: {:error, :replay_attack_suspected}
  end

  defp extract_timestamp(headers) do
    Enum.find_value(headers, nil, fn
      {"webhook-timestamp", ts} ->
        parse_int(ts)

      {"svix-timestamp", ts} ->
        parse_int(ts)

      {"x-slack-request-timestamp", ts} ->
        parse_int(ts)

      {"x-request-timestamp", ts} ->
        parse_int(ts)

      {"x-timestamp", ts} ->
        parse_int(ts)

      {"stripe-signature", v} ->
        v
        |> String.split(",")
        |> Enum.find_value(nil, fn
          "t=" <> ts -> parse_int(ts)
          _ -> nil
        end)

      _ ->
        nil
    end)
  end

  defp parse_int(nil), do: nil
  defp parse_int(""), do: nil
  defp parse_int(v) when is_integer(v), do: v

  defp parse_int(v) when is_binary(v) do
    case Integer.parse(v) do
      {n, ""} -> n
      _ -> nil
    end
  end

  defp parse_int(_), do: nil

  # ── Signature verification ──────────────────────────────────────────────────

  defp extract_signature(headers) do
    Enum.find_value(headers, nil, fn
      {"x-hub-signature-256", "sha256=" <> sig} -> sig
      {"x-hub-signature-256", sig} -> sig
      {"x-signature-256", sig} -> sig
      {"x-webhook-signature", sig} -> sig
      _ -> nil
    end)
  end

  defp secure_compare(a, b) when byte_size(a) == byte_size(b) do
    key = :crypto.strong_rand_bytes(32)
    :crypto.mac(:hmac, :sha256, key, a) == :crypto.mac(:hmac, :sha256, key, b)
  end

  defp secure_compare(_, _), do: false
end
