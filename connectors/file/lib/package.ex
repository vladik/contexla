defmodule Contexla.Connectors.File.Package do
  @moduledoc "Fetches and stores raw file bytes. No format parsing — that belongs in tools."

  @behaviour Contexla.Connectors.Sdk.Connector
  use Contexla.Connectors.Sdk.ConnectorManifest

  alias Contexla.Connectors.Http.Shared.Fields, as: Settings
  alias Contexla.Connectors.Http.Shared, as: HttpHelpers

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
    credentials = connection.credentials || %{}

    if endpoint == "" do
      {:error, :missing_endpoint}
    else
      case HttpHelpers.probe(endpoint, credentials) do
        :ok -> {:ok, %{base_endpoint: endpoint, credentials: credentials}}
        error -> error
      end
    end
  end

  @impl true
  def check_connection(%{base_endpoint: endpoint, credentials: credentials}) do
    HttpHelpers.probe(endpoint, credentials)
  end

  @impl true
  def test_connection(connection) do
    endpoint = (connection.settings || %{})["endpoint"] || ""

    if endpoint == "" do
      {:error, :missing_endpoint}
    else
      HttpHelpers.test(endpoint, connection.credentials)
    end
  end

  @impl true
  def read(%{resource: endpoint}, state) do
    options =
      [url: endpoint, retry: false, receive_timeout: 60_000, decode_body: false]
      |> Keyword.merge(HttpHelpers.auth_options(state.credentials))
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
  def write(%{resource: endpoint, payload: payload} = params, state) do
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
      |> Keyword.merge(HttpHelpers.auth_options(state.credentials))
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

  defp content_type(response) do
    case Req.Response.get_header(response, "content-type") do
      [v | _] -> v |> String.split(";") |> hd() |> String.trim()
      [] -> "application/octet-stream"
    end
  end
end
