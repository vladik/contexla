defmodule Contexla.Platform.Connections.OAuth do
  @moduledoc """
  OAuth2 Authorization Code flow support for connectors.

  Handles authorization URL construction, code-for-token exchange, token
  refresh, and expiry checks. Tokens are stored in `connection.credentials`
  (encrypted). The platform calls `maybe_refresh/2` before every read to
  ensure the access token is fresh.
  """

  alias Contexla.Platform.{Connections, BundleRegistry, Secrets}
  alias Contexla.Platform.Connections.OAuth.StateStore

  @clock_skew_s 60

  # ── Public API ─────────────────────────────────────────────────────────────

  @doc """
  Returns true if the connection has an OAuth2 access token stored in its
  oauth_tokens Secrets slot. Used by the UI to decide whether to show
  "Authorize" or "Re-authorize".
  """
  @spec connected?(map() | nil) :: boolean()
  def connected?(nil), do: false

  def connected?(%{id: nil}), do: false

  def connected?(connection) do
    case Secrets.resolve_for_use("connection", connection.id, "oauth_tokens") do
      {:ok, %{"access_token" => token}, _} when is_binary(token) and token != "" -> true
      _ -> false
    end
  end

  @doc """
  Builds the authorization URL for the given connection and returns it
  alongside the state param stored in `StateStore`.

  `connection_id` may be nil for new (unsaved) connections — the callback
  will update the connection after exchange. Callers must save the connection
  before calling this if they want tokens written back.
  """
  @spec build_authorization_url(map(), map(), String.t(), String.t()) ::
          {:ok, String.t()} | {:error, :no_oauth2_config}
  def build_authorization_url(connection, definition, redirect_uri, user_id) do
    mod = definition.entry_module

    if function_exported?(mod, :oauth2_config, 0) do
      config = mod.oauth2_config()
      state_param = :crypto.strong_rand_bytes(32) |> Base.encode16(case: :lower)

      StateStore.put(
        state_param,
        connection.id || "",
        definition.connector_key,
        user_id
      )

      client_id = (connection.settings || %{})["oauth2_client_id"] || ""

      params =
        Map.merge(
          %{
            "response_type" => "code",
            "client_id" => client_id,
            "redirect_uri" => redirect_uri,
            "scope" => config.scope,
            "state" => state_param
          },
          Map.new(config[:extra_params] || %{}, fn {k, v} -> {to_string(k), to_string(v)} end)
        )

      url = config.authorization_url <> "?" <> URI.encode_query(params)
      {:ok, url}
    else
      {:error, :no_oauth2_config}
    end
  end

  @doc """
  Exchanges an authorization code for tokens and persists them on the connection.

  Looks up the state param in `StateStore`, fetches the connection, posts to the
  provider's token endpoint, and updates `connection.credentials` with:
  - `access_token`
  - `refresh_token` (if provided)
  - `token_expires_at` (Unix seconds, if `expires_in` is provided)
  - `token_scope`

  Returns the updated connection.
  """
  @spec exchange_code(String.t(), String.t(), String.t()) ::
          {:ok, map()} | {:error, term()}
  def exchange_code(code, state_param, redirect_uri) do
    with {:ok, %{connection_id: connection_id, connector_key: connector_key}} <-
           StateStore.pop(state_param),
         {:ok, definition} <- fetch_definition(connector_key),
         {:ok, connection} <- load_connection(connection_id),
         {:ok, client_secret} <- resolve_client_secret(connection_id),
         {:ok, tokens} <- fetch_tokens(connection, client_secret, definition, code, redirect_uri) do
      store_tokens(connection, tokens)
    end
  end

  @doc """
  Refreshes the access token if it is expired or about to expire (within 60s).
  No-op for connectors without `oauth2_config/0` or connections without a refresh token.
  On `invalid_grant`, re-reads the connection from DB in case a concurrent refresh
  already succeeded.
  """
  @spec maybe_refresh(map(), map()) :: {:ok, map()} | {:error, term()}
  def maybe_refresh(connection, definition) do
    mod = definition.entry_module

    if function_exported?(mod, :oauth2_config, 0) and token_needs_refresh?(connection) do
      do_refresh(connection, definition)
    else
      {:ok, connection}
    end
  end

  # ── Private ────────────────────────────────────────────────────────────────

  defp token_needs_refresh?(connection) do
    creds = connection.credentials || %{}
    refresh_token = creds["refresh_token"]
    expires_at = creds["token_expires_at"]

    if is_nil(refresh_token) or refresh_token == "" do
      false
    else
      case expires_at do
        nil -> false
        ts -> System.os_time(:second) + @clock_skew_s >= ts
      end
    end
  end

  defp do_refresh(connection, definition) do
    config = definition.entry_module.oauth2_config()
    creds = connection.credentials || %{}

    # Read the token slot once — the same call provides both the refresh_token
    # and the pre-call version for CAS so they always correspond.
    # If the slot is gone the tokens have been revoked; do not proceed.
    token_slot =
      case Secrets.resolve_for_use("connection", connection.id, "oauth_tokens") do
        {:ok, _, _} = ok -> ok
        {:error, :not_found} -> {:error, :token_slot_not_found}
        {:error, reason} -> {:error, {:credential_resolution_failed, reason}}
      end

    with {:ok, slot_tokens, pre_call_version} <- token_slot,
         {:ok, pre_call_usage} <-
           Secrets.get_usage_for_slot("connection", connection.id, "oauth_tokens") do
      pre_call_secret_id = pre_call_usage.secret_id

      body = %{
        "grant_type" => "refresh_token",
        "refresh_token" => slot_tokens["refresh_token"] || creds["refresh_token"],
        "client_id" => (connection.settings || %{})["oauth2_client_id"] || "",
        "client_secret" => creds["oauth2_client_secret"] || ""
      }

      opts =
        [url: config.token_url, form: body, retry: false, receive_timeout: 15_000]
        |> Keyword.merge(Application.get_env(:contexla, :req_options, []))

      case Req.post(opts) do
        {:ok, %Req.Response{status: 200, body: body}} ->
          tokens = decode_token_response(body, slot_tokens)
          store_tokens(connection, tokens, pre_call_version, pre_call_secret_id)

        {:ok, %Req.Response{body: %{"error" => "invalid_grant"}}} ->
          # Concurrent refresh may have already succeeded — re-read token state from Secrets
          case Secrets.resolve_for_use("connection", connection.id, "oauth_tokens") do
            {:ok, latest_tokens, _} ->
              enriched = %{connection | credentials: Map.merge(creds, latest_tokens)}

              if token_needs_refresh?(enriched),
                do: {:error, :token_refresh_failed},
                else: {:ok, enriched}

            {:error, _} ->
              {:error, :token_refresh_failed}
          end

        {:ok, %Req.Response{}} ->
          {:error, :token_refresh_failed}

        {:error, reason} ->
          {:error, {:token_refresh_error, reason}}
      end
    end
  end

  defp fetch_tokens(connection, client_secret, definition, code, redirect_uri) do
    config = definition.entry_module.oauth2_config()

    body = %{
      "grant_type" => "authorization_code",
      "code" => code,
      "redirect_uri" => redirect_uri,
      "client_id" => (connection.settings || %{})["oauth2_client_id"] || "",
      "client_secret" => client_secret
    }

    opts =
      [url: config.token_url, form: body, retry: false, receive_timeout: 15_000]
      |> Keyword.merge(Application.get_env(:contexla, :req_options, []))

    case Req.post(opts) do
      {:ok, %Req.Response{status: 200, body: body}} ->
        {:ok, decode_token_response(body, %{})}

      {:ok, %Req.Response{}} ->
        {:error, :token_exchange_failed}

      {:error, reason} ->
        {:error, {:token_exchange_error, reason}}
    end
  end

  defp resolve_client_secret(connection_id) do
    case Secrets.resolve_for_use("connection", connection_id, "oauth_client") do
      {:ok, %{"oauth2_client_secret" => secret}, _} -> {:ok, secret}
      {:ok, _, _} -> {:ok, ""}
      {:error, :not_found} -> {:ok, ""}
      {:error, reason} -> {:error, {:credential_resolution_failed, reason}}
    end
  end

  defp decode_token_response(body, _prior) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, map} -> decode_token_response(map, %{})
      _ -> %{}
    end
  end

  defp decode_token_response(body, prior) when is_map(body) do
    expires_at =
      case body["expires_in"] do
        n when is_integer(n) -> System.os_time(:second) + n
        _ -> nil
      end

    # Preserve existing refresh_token if the provider omits it in the response
    refresh_token = body["refresh_token"] || prior["refresh_token"]

    %{
      "access_token" => body["access_token"],
      "refresh_token" => refresh_token,
      "token_expires_at" => expires_at,
      "token_scope" => body["scope"]
    }
    |> Map.reject(fn {_, v} -> is_nil(v) end)
  end

  defp store_tokens(connection, tokens, pre_call_version \\ nil, pre_call_secret_id \\ nil) do
    case Connections.store_oauth_tokens(connection.id, tokens, pre_call_version, pre_call_secret_id) do
      {:ok, stored_tokens} ->
        {:ok,
         %{connection | credentials: Map.merge(connection.credentials || %{}, stored_tokens)}}

      {:error, _} = err ->
        err
    end
  end

  defp load_connection(""), do: {:error, :connection_not_found}

  defp load_connection(id) do
    case Connections.fetch_connection(id) do
      {:ok, _} = ok -> ok
      {:error, :not_found} -> {:error, :connection_not_found}
    end
  end

  defp fetch_definition(connector_key) do
    case BundleRegistry.fetch_connector(connector_key) do
      {:ok, _} = ok -> ok
      {:error, :not_found} -> {:error, {:unknown_connector, connector_key}}
    end
  end
end
