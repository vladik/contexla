defmodule Contexla.Connectors.Http.Shared do
  @moduledoc """
  Shared HTTP utilities for HTTP-based connector packages.

  Provides auth header building and URL probing so connector implementations
  share a single tested copy of these primitives instead of duplicating them.

  ## Usage

      alias Contexla.Connectors.Http.Shared, as: HttpHelpers

      def open_connection(connection) do
        endpoint = (connection.settings || %{})["endpoint"] || ""
        credentials = connection.credentials || %{}
        if endpoint == "", do: {:error, :missing_endpoint},
          else: case HttpHelpers.probe(endpoint, credentials) do
            :ok -> {:ok, %{base_endpoint: endpoint, credentials: credentials}}
            error -> error
          end
      end

      def check_connection(%{base_endpoint: url, credentials: credentials}),
        do: HttpHelpers.probe(url, credentials)

      def test_connection(connection) do
        endpoint = (connection.settings || %{})["endpoint"] || ""
        if endpoint == "", do: {:error, :missing_endpoint},
          else: HttpHelpers.test(endpoint, connection.credentials)
      end
  """

  @doc """
  Returns Req options for the given credentials map.

  Supports: bearer token, basic auth, API key via header, API key via
  query param. Returns `[]` for nil or unrecognised credentials.
  """
  def auth_options(%{"auth_type" => "bearer", "token" => token}) do
    [headers: [{"authorization", "Bearer #{token}"}]]
  end

  def auth_options(%{"auth_type" => "basic", "username" => u, "password" => p}) do
    [headers: [{"authorization", "Basic #{Base.encode64("#{u}:#{p}")}"}]]
  end

  def auth_options(%{
        "auth_type" => "api_key_header",
        "header_name" => name,
        "header_value" => value
      }) do
    [headers: [{name, value}]]
  end

  def auth_options(%{
        "auth_type" => "api_key_query",
        "param_name" => name,
        "param_value" => value
      }) do
    [params: [{name, value}]]
  end

  def auth_options(_), do: []

  @doc """
  Sends a HEAD request to `url`. Returns `:ok` for **any** HTTP response —
  the endpoint is reachable. Returns `{:error, :connection_unavailable}` on
  network failure.

  Use this in `check_connection/1` where any HTTP response means upstream is up.
  """
  @spec probe(String.t(), map() | nil) :: :ok | {:error, :connection_unavailable}
  def probe(url, credentials) do
    options =
      [url: url, retry: false, receive_timeout: 10_000, decode_body: false, method: :head]
      |> Keyword.merge(auth_options(credentials))
      |> Keyword.merge(Application.get_env(:contexla, :req_options, []))

    case Req.request(options) do
      {:ok, _} -> :ok
      {:error, _} -> {:error, :connection_unavailable}
    end
  end

  @doc """
  Sends a HEAD request to `url`. Returns `:ok` for 2xx–4xx responses,
  `{:error, {:http_status, status}}` for 5xx, `{:error, :connection_unavailable}`
  on network failure.

  Use this in `test_connection/1`. Accepts 4xx because the user may not have
  correct credentials yet when first creating the connection.
  """
  @spec test(String.t(), map() | nil) :: :ok | {:error, term()}
  def test(url, credentials) do
    options =
      [url: url, retry: false, receive_timeout: 10_000, decode_body: false, method: :head]
      |> Keyword.merge(auth_options(credentials))
      |> Keyword.merge(Application.get_env(:contexla, :req_options, []))

    case Req.request(options) do
      {:ok, %Req.Response{status: status}} when status in 200..499 -> :ok
      {:ok, %Req.Response{status: status}} -> {:error, {:http_status, status}}
      {:error, _} -> {:error, :connection_unavailable}
    end
  end
end
