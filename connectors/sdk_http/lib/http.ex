defmodule Contexla.Connectors.Sdk.Http do
  @moduledoc """
  Shared HTTP utilities for HTTP-based connector packages.

  Provides auth header building and URL probing so connector implementations
  share a single tested copy of these primitives instead of duplicating them.

  ## Usage

      alias Contexla.Connectors.Sdk.Http, as: HttpHelpers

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
  Returns `{:ok, req_opts}` for the given credentials map, or
  `{:error, :malformed_auth_config}` when an `auth_type` is configured but
  required fields are missing, nil, or empty.

  Supports: bearer token, basic auth, API key via header, API key via query
  param. `nil`, an empty map, or `auth_type: "none"` are the anonymous paths
  and return `{:ok, []}`. Any other `auth_type` with missing or blank required
  fields is a hard error — the request must not proceed unauthenticated.
  """
  def auth_options(%{"auth_type" => "bearer", "token" => token})
      when is_binary(token) and token != "" do
    {:ok, [headers: [{"authorization", "Bearer #{token}"}]]}
  end

  def auth_options(%{"auth_type" => "basic", "username" => u, "password" => p})
      when is_binary(u) and u != "" and is_binary(p) do
    {:ok, [headers: [{"authorization", "Basic #{Base.encode64("#{u}:#{p}")}"}]]}
  end

  def auth_options(%{
        "auth_type" => "api_key_header",
        "header_name" => name,
        "header_value" => value
      })
      when is_binary(name) and name != "" and is_binary(value) and value != "" do
    {:ok, [headers: [{name, value}]]}
  end

  def auth_options(%{
        "auth_type" => "api_key_query",
        "param_name" => name,
        "param_value" => value
      })
      when is_binary(name) and name != "" and is_binary(value) and value != "" do
    {:ok, [params: [{name, value}]]}
  end

  # Explicitly configured as anonymous — no credentials required.
  def auth_options(%{"auth_type" => auth_type}) when auth_type in [nil, "", "none"],
    do: {:ok, []}

  # auth_type is set but unrecognized, or required fields are missing or blank.
  def auth_options(%{"auth_type" => _}), do: {:error, :malformed_auth_config}

  # Nil or empty map — no credentials configured; anonymous.
  def auth_options(nil), do: {:ok, []}
  def auth_options(%{} = c) when map_size(c) == 0, do: {:ok, []}

  # Non-empty map without an auth_type key — an incompatible Secret was assigned
  # to an HTTP connection slot. Fail closed rather than silently treating as anonymous.
  def auth_options(%{}), do: {:error, :malformed_auth_config}

  # Non-map input (unexpected) — treat as anonymous.
  def auth_options(_), do: {:ok, []}

  @doc """
  Sends a HEAD request to `url`. Returns `:ok` for **any** HTTP response —
  the endpoint is reachable. Returns `{:error, :connection_unavailable}` on
  network failure.

  Use this in `check_connection/1` where any HTTP response means upstream is up.
  """
  @spec probe(String.t(), map() | nil) ::
          :ok | {:error, :connection_unavailable | :malformed_auth_config}
  def probe(url, credentials) do
    with {:ok, auth_opts} <- auth_options(credentials) do
      options =
        [url: url, retry: false, receive_timeout: 10_000, decode_body: false, method: :head]
        |> Keyword.merge(auth_opts)
        |> Keyword.merge(Application.get_env(:contexla, :req_options, []))

      case Req.request(options) do
        {:ok, _} -> :ok
        {:error, _} -> {:error, :connection_unavailable}
      end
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
    with {:ok, auth_opts} <- auth_options(credentials) do
      options =
        [url: url, retry: false, receive_timeout: 10_000, decode_body: false, method: :head]
        |> Keyword.merge(auth_opts)
        |> Keyword.merge(Application.get_env(:contexla, :req_options, []))

      case Req.request(options) do
        {:ok, %Req.Response{status: status}} when status in 200..499 -> :ok
        {:ok, %Req.Response{status: status}} -> {:error, {:http_status, status}}
        {:error, _} -> {:error, :connection_unavailable}
      end
    end
  end
end
