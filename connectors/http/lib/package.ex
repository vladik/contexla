defmodule Contexla.Connectors.Http.Package do
  @moduledoc "Makes HTTP requests and returns the response body. JSON responses are auto-parsed."

  @behaviour Contexla.Connectors.Sdk.Connector
  use Contexla.Connectors.Sdk.ConnectorManifest

  alias Contexla.Connectors.Sdk.Settings.Fields, as: Settings

  @max_bytes 32 * 1024 * 1024

  @impl true
  def label, do: "HTTP"

  @impl true
  def capabilities, do: [:read, :write]

  @impl true
  def settings_fields, do: Settings.endpoint() ++ Settings.http_auth()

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
        {:ok, _} -> {:ok, %{base_endpoint: endpoint, credentials: connection.credentials || %{}}}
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
  def read(%{endpoint: endpoint}, state) do
    options =
      [url: endpoint, retry: false, receive_timeout: 30_000, decode_body: false]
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
  def write(%{endpoint: endpoint, payload: payload} = params, state) do
    method = Map.get(params, :method, :post)

    options =
      [
        url: endpoint,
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
