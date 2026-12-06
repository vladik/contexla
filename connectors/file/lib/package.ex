defmodule Contexla.Connectors.File.Package do
  @moduledoc "Fetches and stores raw file bytes. No format parsing — that belongs in tools."

  @behaviour Contexla.Connectors.Sdk.Connector
  use Contexla.Connectors.Sdk.ConnectorManifest

  alias Contexla.Connectors.Sdk.Settings.Fields, as: Settings

  @max_bytes 50 * 1024 * 1024

  @impl true
  def label, do: "File"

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
      [url: endpoint, retry: false, receive_timeout: 60_000, decode_body: false]
      |> Keyword.merge(auth_options(state.credentials))
      |> Keyword.merge(Application.get_env(:contexla, :req_options, []))

    case Req.get(options) do
      {:ok, %Req.Response{status: status, body: body} = response}
      when status in 200..299 and is_binary(body) and byte_size(body) <= @max_bytes ->
        media_type = content_type(response)
        {:ok,
         %{
           data: body,
           raw: body,
           media_type: media_type,
           checksum: :crypto.hash(:sha256, body) |> Base.encode16(case: :lower),
           excerpt: nil,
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
    method = Map.get(params, :method, :put)

    options =
      [
        url: endpoint,
        method: method,
        retry: false,
        receive_timeout: 60_000,
        body: payload,
        headers: [{"content-type", "application/octet-stream"}],
        decode_body: false
      ]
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
