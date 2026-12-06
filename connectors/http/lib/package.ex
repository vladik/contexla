defmodule Contexla.Connectors.Http.Package do
  @moduledoc "Makes HTTP requests and returns the response body. JSON responses are auto-parsed."

  @behaviour Contexla.Connectors.Sdk.Connector
  use Contexla.Connectors.Sdk.ConnectorManifest

  alias Contexla.Connectors.Sdk.Settings.Fields, as: Settings

  @max_bytes 32 * 1024 * 1024

  @signature_headers ~w(x-signature x-webhook-signature x-hub-signature-256 x-hmac-signature)

  @impl true
  def label, do: "HTTP"

  @impl true
  def capabilities, do: [:read, :write, :receive]

  @impl true
  def settings_fields, do: Settings.endpoint() ++ Settings.http_auth() ++ Settings.signing_secret()

  @impl true
  def open_connection(connection) do
    endpoint = (connection.settings || %{})["endpoint"] || ""

    if endpoint == "" do
      {:error, :missing_endpoint}
    else
      options =
        [url: endpoint, retry: false, receive_timeout: 10_000, decode_body: false, method: :head]
        |> Keyword.merge(auth_options(connection.credentials))
        |> Keyword.merge(Application.get_env(:contexla, :req_options, []))

      case Req.request(options) do
        {:ok, _} -> {:ok, %{base_endpoint: String.trim_trailing(endpoint, "/"), credentials: connection.credentials || %{}}}
        {:error, _} -> {:error, :connection_unavailable}
      end
    end
  end

  @impl true
  def check_connection(%{base_endpoint: endpoint, credentials: credentials}) do
    options =
      [url: endpoint, retry: false, receive_timeout: 10_000, decode_body: false, method: :head]
      |> Keyword.merge(auth_options(credentials))
      |> Keyword.merge(Application.get_env(:contexla, :req_options, []))

    case Req.request(options) do
      {:ok, _} -> :ok
      {:error, _} -> {:error, :connection_unavailable}
    end
  end

  @impl true
  def read(%{endpoint: path}, state) do
    url = resolve_url(state, path)

    options =
      [url: url, retry: false, receive_timeout: 30_000, decode_body: false]
      |> Keyword.merge(auth_options(state.credentials))
      |> Keyword.merge(Application.get_env(:contexla, :req_options, []))

    case Req.get(options) do
      {:ok, %Req.Response{status: status, body: body} = response}
      when status in 200..299 and is_binary(body) and byte_size(body) <= @max_bytes ->
        media_type = content_type(response)
        {:ok,
         %{
           data: maybe_parse_json(body, media_type),
           raw: body,
           media_type: media_type,
           checksum: :crypto.hash(:sha256, body) |> Base.encode16(case: :lower),
           excerpt: safe_excerpt(body),
           fetched_at: DateTime.utc_now(:second)
         }}

      {:ok, %Req.Response{status: status}} when status in 200..299 ->
        {:error, :response_too_large}

      {:ok, %Req.Response{status: status}} ->
        {:error, {:http_status, status}}

      {:error, _reason} ->
        {:error, :connection_unavailable}
    end
  end

  @impl true
  def write(%{endpoint: path, payload: payload} = params, state) do
    method = Map.get(params, :method, :post)
    url = resolve_url(state, path)

    options =
      [
        url: url,
        method: method,
        retry: false,
        receive_timeout: 60_000,
        body: encode_payload(payload),
        decode_body: false
      ]
      |> Keyword.merge(payload_content_type(payload))
      |> Keyword.merge(auth_options(state.credentials))
      |> Keyword.merge(Application.get_env(:contexla, :req_options, []))

    case Req.request(options) do
      {:ok, %Req.Response{status: status}} when status in 200..299 ->
        {:ok, %{ref: nil, written_at: DateTime.utc_now(:second)}}

      {:ok, %Req.Response{status: status}} ->
        {:error, {:http_status, status}}

      {:error, _reason} ->
        {:error, :connection_unavailable}
    end
  end

  @impl true
  def fetch_page(%{endpoint: path}, cursor, state) do
    url =
      case cursor do
        :first -> resolve_url(state, path)
        {:cursor, next_url} -> next_url
        {:offset, n} -> resolve_url(state, path) |> append_query_param("offset", n)
        {:page, n} -> resolve_url(state, path) |> append_query_param("page", n)
      end

    options =
      [url: url, retry: false, receive_timeout: 30_000, decode_body: false]
      |> Keyword.merge(auth_options(state.credentials))
      |> Keyword.merge(Application.get_env(:contexla, :req_options, []))

    case Req.get(options) do
      {:ok, %Req.Response{status: status, body: body, headers: resp_headers}}
      when status in 200..299 and is_binary(body) and byte_size(body) <= @max_bytes ->
        items =
          case Jason.decode(body) do
            {:ok, list} when is_list(list) -> list
            {:ok, item} -> [item]
            _ -> []
          end

        {:ok,
         %{
           items: items,
           next_cursor: parse_next_cursor(resp_headers, cursor, items),
           raw: body,
           fetched_at: DateTime.utc_now(:second)
         }}

      {:ok, %Req.Response{status: status}} when status in 200..299 ->
        {:error, :response_too_large}

      {:ok, %Req.Response{status: status}} ->
        {:error, {:http_status, status}}

      {:error, _reason} ->
        {:error, :connection_unavailable}
    end
  end

  @impl true
  def validate_webhook(connection, %{headers: headers, body: body}) do
    secret = (connection.credentials || %{})["signing_secret"]

    cond do
      is_nil(secret) or secret == "" ->
        :ok

      true ->
        sig =
          Enum.find_value(headers, fn {k, v} ->
            if k in @signature_headers, do: v
          end)

        case sig do
          nil ->
            {:error, :missing_signature}

          "sha256=" <> hex ->
            verify_hmac(body, secret, hex)

          hex ->
            verify_hmac(body, secret, hex)
        end
    end
  end

  @impl true
  def test_connection(connection) do
    endpoint = (connection.settings || %{})["endpoint"] || ""

    if endpoint == "" do
      {:error, :missing_endpoint}
    else
      options =
        [url: endpoint, retry: false, receive_timeout: 10_000, decode_body: false, method: :head]
        |> Keyword.merge(auth_options(connection.credentials))
        |> Keyword.merge(Application.get_env(:contexla, :req_options, []))

      case Req.request(options) do
        {:ok, %Req.Response{status: status}} when status in 200..499 -> :ok
        {:ok, %Req.Response{status: status}} -> {:error, {:http_status, status}}
        {:error, _reason} -> {:error, :connection_unavailable}
      end
    end
  end

  defp resolve_url(%{base_endpoint: base}, path) when is_binary(path) do
    if String.starts_with?(path, ["http://", "https://"]) do
      path
    else
      base <> "/" <> String.trim_leading(path, "/")
    end
  end

  defp resolve_url(_, path), do: path

  defp append_query_param(url, name, value) do
    sep = if String.contains?(url, "?"), do: "&", else: "?"
    url <> sep <> URI.encode_query(%{name => value})
  end

  defp parse_next_cursor(resp_headers, prev_cursor, items) do
    link =
      case resp_headers do
        %{"link" => [v | _]} -> v
        _ -> nil
      end

    if link do
      case Regex.run(~r/<([^>]+)>;\s*rel="next"/, link, capture: :all_but_first) do
        [url] -> {:cursor, url}
        _ -> :done
      end
    else
      case {prev_cursor, items} do
        {_, []} -> :done
        {{:offset, n}, _} -> {:offset, n + length(items)}
        {{:page, n}, _} -> {:page, n + 1}
        _ -> :done
      end
    end
  end

  defp verify_hmac(body, secret, received_hex) do
    expected =
      :crypto.mac(:hmac, :sha256, secret, body)
      |> Base.encode16(case: :lower)

    comparison_key = :crypto.strong_rand_bytes(32)

    if :crypto.mac(:hmac, :sha256, comparison_key, expected) ==
         :crypto.mac(:hmac, :sha256, comparison_key, String.downcase(received_hex)) do
      :ok
    else
      {:error, :invalid_signature}
    end
  end

  defp content_type(response) do
    case Req.Response.get_header(response, "content-type") do
      [v | _] -> v |> String.split(";") |> hd() |> String.trim()
      [] -> "application/octet-stream"
    end
  end

  defp maybe_parse_json(body, media_type) do
    if String.contains?(media_type || "", "json") do
      case Jason.decode(body) do
        {:ok, parsed} -> parsed
        _ -> body
      end
    else
      body
    end
  end

  defp safe_excerpt(body) do
    slice = String.slice(body, 0, 2_000)
    if String.valid?(slice), do: slice, else: nil
  end

  defp encode_payload(payload) when is_map(payload), do: Jason.encode!(payload)
  defp encode_payload(payload), do: payload

  defp payload_content_type(payload) when is_map(payload),
    do: [headers: [{"content-type", "application/json"}]]

  defp payload_content_type(_), do: []

  defp auth_options(%{"auth_type" => "bearer", "token" => token}) do
    [headers: [{"authorization", "Bearer #{token}"}]]
  end

  defp auth_options(%{"auth_type" => "basic", "username" => u, "password" => p}) do
    [headers: [{"authorization", "Basic #{Base.encode64("#{u}:#{p}")}"}]]
  end

  defp auth_options(%{"auth_type" => "api_key_header", "header_name" => name, "header_value" => value}) do
    [headers: [{name, value}]]
  end

  defp auth_options(%{"auth_type" => "api_key_query", "param_name" => name, "param_value" => value}) do
    [params: [{name, value}]]
  end

  defp auth_options(_), do: []
end
