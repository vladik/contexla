defmodule Contexla.Platform.Connections do
  @moduledoc """
  Public facade for managing Connections and their lifecycle.

  A Connection pairs a Connector package with settings and an external system
  endpoint. Credential values (tokens, passwords, signing secrets) are stored
  in the Secrets domain and resolved at dispatch time — they are never persisted
  in the `connections` table or passed through job args.

  ## Credential slots per connection

  - `"credentials"` — static auth config: auth_type, token, username, password,
    header_name/value, param_name/value, signing_secret. Managed by admins;
    replaced via `create_connection` / `update_connection`.
  - `"oauth_client"` — OAuth2 client credentials: oauth2_client_secret.
    Admin-managed; may be shared across connections.
  - `"oauth_tokens"` — dynamic token state: access_token, refresh_token,
    token_expires_at, token_scope. Updated by the OAuth runtime via
    `store_oauth_tokens/2`; never touched by admin credential rotation.

  Credential updates (including OAuth token exchange) close any open sessions so
  the next request picks up the fresh credentials. Changes are broadcast via
  `Contexla.PubSub` on `"connection_sessions"` so all nodes invalidate cached
  sessions for the affected connection.
  """

  alias Contexla.Platform.{Repo, Secrets, AuditLog, BundleRegistry}
  alias Contexla.Platform.Identity.UserContext
  alias Contexla.Platform.Connections.Connection
  alias Contexla.Platform.Connections.ConnectionStore
  alias Contexla.Platform.Connections.Gateway.{Guard, Sessions}
  alias Contexla.Platform.Secrets.{Secret, SecretStore, Usage}

  @oauth_token_fields ~w(access_token refresh_token token_expires_at token_scope)
  @oauth_client_fields ~w(oauth2_client_secret)

  def list_connections, do: ConnectionStore.list_all()

  def get_connection!(id), do: ConnectionStore.get!(id)

  def fetch_connection(id) do
    case ConnectionStore.get(id) do
      nil -> {:error, :not_found}
      connection -> {:ok, connection}
    end
  end

  def create_connection(%UserContext{role: :admin} = ctx, attrs) do
    {cred_input, conn_attrs} = extract_credential_input(attrs)

    with :ok <- validate_credential_secret_payload(cred_input, conn_attrs) do
      changeset = %Connection{} |> Connection.changeset(conn_attrs)

      Repo.transaction(fn ->
        connection =
          case ConnectionStore.insert(changeset) do
            {:ok, conn} -> conn
            {:error, cs} -> Repo.rollback(cs)
          end

        case assign_credentials(ctx, connection, cred_input) do
          :ok -> :ok
          {:error, reason} -> Repo.rollback(reason)
        end

        _ =
          AuditLog.record(ctx, %{
            action: "connection.created",
            resource_type: "connection",
            resource_id: connection.id,
            metadata: %{"connector_key" => connection.connector_key}
          })

        connection
      end)
    end
  end

  def create_connection(%UserContext{}, _attrs), do: {:error, :unauthorized}

  def update_connection(%UserContext{role: :admin} = ctx, %Connection{} = connection, attrs) do
    {cred_input, conn_attrs} = extract_credential_input(attrs)

    # Merge the existing connector_key and settings so show_when conditions on
    # credential fields evaluate correctly when only the credential secret changes.
    validation_attrs =
      Map.merge(
        %{"connector_key" => connection.connector_key, "settings" => connection.settings || %{}},
        conn_attrs
      )

    with :ok <- validate_credential_secret_payload(cred_input, validation_attrs) do
      changeset = connection |> Connection.changeset(conn_attrs)

      result =
        Repo.transaction(fn ->
          updated =
            case ConnectionStore.update(changeset) do
              {:ok, conn} -> conn
              {:error, cs} -> Repo.rollback(cs)
            end

          case assign_credentials(ctx, updated, cred_input) do
            :ok -> :ok
            {:error, reason} -> Repo.rollback(reason)
          end

          _ =
            AuditLog.record(ctx, %{
              action: "connection.updated",
              resource_type: "connection",
              resource_id: updated.id,
              metadata: %{"connector_key" => updated.connector_key}
            })

          updated
        end)

      case result do
        {:ok, updated} ->
          Sessions.close(updated.id)
          Guard.reset(updated.id)

          Phoenix.PubSub.broadcast(
            Contexla.PubSub,
            "connection_sessions",
            {:close_session, updated.id}
          )

          {:ok, updated}

        {:error, _} = error ->
          error
      end
    end
  end

  def update_connection(%UserContext{}, %Connection{}, _attrs), do: {:error, :unauthorized}

  def delete_connection(%UserContext{role: :admin} = ctx, %Connection{} = connection) do
    result =
      Repo.transaction(fn ->
        deleted =
          case ConnectionStore.delete(connection) do
            {:ok, d} -> d
            {:error, cs} -> Repo.rollback(cs)
          end

        case Secrets.unassign_resource("connection", deleted.id) do
          :ok -> deleted
          {:error, reason} -> Repo.rollback(reason)
        end
      end)

    case result do
      {:ok, deleted} ->
        Sessions.close(deleted.id)
        Guard.reset(deleted.id)

        _ =
          AuditLog.record(ctx, %{
            action: "connection.deleted",
            resource_type: "connection",
            resource_id: deleted.id,
            metadata: %{"connector_key" => deleted.connector_key}
          })

        {:ok, deleted}

      {:error, _} = error ->
        error
    end
  end

  def delete_connection(%UserContext{}, %Connection{}), do: {:error, :unauthorized}

  def change_connection(%Connection{} = connection, attrs \\ %{}) do
    Connection.changeset(connection, attrs)
  end

  @doc """
  System-level OAuth token storage. Atomically updates (or creates) the
  `oauth_tokens` Secret slot for the given connection. No UserContext required.

  On concurrent version conflict, reads and returns the latest tokens already
  written by the competing process.

  Returns `{:ok, token_map}` or `{:error, reason}`.
  """
  def store_oauth_tokens(
        connection_id,
        tokens,
        pre_call_version \\ nil,
        pre_call_secret_id \\ nil
      )
      when is_map(tokens) do
    token_fields =
      tokens
      |> Map.take(@oauth_token_fields)
      |> Map.reject(fn {_, v} -> is_nil(v) end)

    result =
      case Secrets.resolve_for_use("connection", connection_id, "oauth_tokens") do
        {:ok, _existing, current_version} ->
          # Use the caller-supplied pre-call version for CAS when available;
          # fall back to the just-read version otherwise.
          cas_version = pre_call_version || current_version
          do_replace_oauth_tokens(connection_id, token_fields, cas_version, pre_call_secret_id)

        {:error, :not_found} ->
          if pre_call_version != nil do
            # Slot existed when refresh started but was removed in the meantime — tokens revoked.
            # Must not recreate the slot; doing so would bypass the revocation.
            {:error, :token_slot_revoked}
          else
            case create_oauth_token_slot(connection_id, token_fields) do
              :ok -> {:ok, token_fields}
              error -> error
            end
          end

        {:error, :disabled} ->
          {:error, :token_slot_disabled}

        {:error, :expired} ->
          {:error, :token_slot_expired}
      end

    if match?({:ok, _}, result) do
      Sessions.close(connection_id)
      Guard.reset(connection_id)

      Phoenix.PubSub.broadcast(
        Contexla.PubSub,
        "connection_sessions",
        {:close_session, connection_id}
      )
    end

    result
  end

  # ── Private ──────────────────────────────────────────────────────────────────

  defp extract_credential_input(attrs) do
    normalized = for {k, v} <- attrs, into: %{}, do: {to_string(k), v}

    # Explicit Secret rebind takes precedence over inline credential fields
    case Map.get(normalized, "credentials_secret_id") do
      id when is_binary(id) and id != "" ->
        conn_attrs = Map.drop(normalized, ["credentials", "credentials_secret_id"])
        {{:assign_existing, "credentials", id}, conn_attrs}

      _ ->
        cred_map =
          case Map.get(normalized, "credentials") do
            m when is_map(m) -> for {k, v} <- m, into: %{}, do: {to_string(k), v}
            _ -> %{}
          end

        cred_input =
          cond do
            Map.get(cred_map, "auth_type") == "none" -> {:clear}
            map_size(cred_map) > 0 -> {:new_creds, cred_map}
            true -> {:keep}
          end

        {cred_input, Map.delete(normalized, "credentials")}
    end
  end

  defp assign_credentials(_ctx, _connection, {:keep}), do: :ok

  defp assign_credentials(ctx, connection, {:assign_existing, slot, secret_id}) do
    case Secrets.assign(ctx, secret_id, "connection", connection.id, slot) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp assign_credentials(ctx, connection, {:clear}) do
    with :ok <- clear_slot(ctx, connection.id, "credentials"),
         :ok <- clear_slot(ctx, connection.id, "oauth_client"),
         :ok <- clear_slot(ctx, connection.id, "oauth_tokens") do
      :ok
    end
  end

  defp assign_credentials(ctx, connection, {:new_creds, cred_map}) do
    token_map =
      cred_map
      |> Map.take(@oauth_token_fields)
      |> Map.reject(fn {_, v} -> is_nil(v) end)

    oauth_client_creds =
      cred_map
      |> Map.take(@oauth_client_fields)
      |> Map.reject(fn {_, v} -> is_nil(v) or v == "" end)

    static_creds =
      cred_map
      |> Map.drop(@oauth_token_fields ++ @oauth_client_fields)
      |> Map.reject(fn {_, v} -> is_nil(v) end)

    with :ok <- assign_static_credentials(ctx, connection, static_creds),
         :ok <- assign_oauth_client(ctx, connection, oauth_client_creds) do
      if map_size(token_map) > 0 do
        case store_oauth_tokens(connection.id, token_map) do
          {:ok, _} -> :ok
          error -> error
        end
      else
        :ok
      end
    end
  end

  defp clear_slot(ctx, connection_id, slot) do
    case Secrets.unassign(ctx, "connection", connection_id, slot) do
      :ok -> :ok
      {:error, :not_found} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp assign_static_credentials(_ctx, _connection, creds) when map_size(creds) == 0, do: :ok

  defp assign_static_credentials(ctx, connection, creds) do
    # Always unassign and create a new private Secret — never replace a potentially
    # shared Secret in-place. The unassigned Secret remains for other consumers.
    with :ok <- clear_slot(ctx, connection.id, "credentials") do
      create_credential_secret(ctx, connection.id, connection.name, creds)
    end
  end

  defp assign_oauth_client(_ctx, _connection, creds) when map_size(creds) == 0, do: :ok

  defp assign_oauth_client(ctx, connection, creds) do
    # Same create-and-rebind semantics: never replace a shared oauth_client Secret.
    with :ok <- clear_slot(ctx, connection.id, "oauth_client") do
      create_oauth_client_secret(ctx, connection.id, connection.name, creds)
    end
  end

  defp create_credential_secret(ctx, connection_id, connection_name, payload) do
    suffix = System.unique_integer([:positive, :monotonic])
    secret_name = "conn-#{connection_id}-credentials-#{suffix}"

    with {:ok, meta} <-
           Secrets.create(
             ctx,
             %{name: secret_name, description: "Credentials: #{connection_name}"},
             payload
           ),
         {:ok, _} <- Secrets.assign(ctx, meta.id, "connection", connection_id, "credentials") do
      :ok
    end
  end

  defp create_oauth_client_secret(ctx, connection_id, connection_name, payload) do
    suffix = System.unique_integer([:positive, :monotonic])
    secret_name = "conn-#{connection_id}-oauth-client-#{suffix}"

    with {:ok, meta} <-
           Secrets.create(
             ctx,
             %{name: secret_name, description: "OAuth client: #{connection_name}"},
             payload
           ),
         {:ok, _} <- Secrets.assign(ctx, meta.id, "connection", connection_id, "oauth_client") do
      :ok
    end
  end

  # Atomically replaces OAuth tokens with version + secret_id CAS.
  # Passing expected_secret_id into system_replace_for_use verifies identity
  # inside the transaction, closing the TOCTOU gap between the pre-call read
  # and the write.
  defp do_replace_oauth_tokens(connection_id, token_fields, expected_version, expected_secret_id) do
    case Secrets.system_replace_for_use(
           "connection",
           connection_id,
           "oauth_tokens",
           token_fields,
           expected_version,
           expected_secret_id
         ) do
      {:ok, _new_version} ->
        {:ok, token_fields}

      {:error, :secret_id_mismatch} ->
        {:error, :token_slot_identity_mismatch}

      {:error, reason} when reason in [:version_mismatch, :version_conflict] ->
        # A concurrent refresh already wrote new tokens — return what's there now
        case Secrets.resolve_for_use("connection", connection_id, "oauth_tokens") do
          {:ok, latest, _} -> {:ok, latest}
          error -> error
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp create_oauth_token_slot(connection_id, tokens) do
    secret_name = "conn-#{connection_id}-oauth-tokens"

    Repo.transaction(fn ->
      secret =
        case %Secret{}
             |> Secret.create_changeset(%{name: secret_name, created_by_user_id: nil}, tokens)
             |> Repo.insert() do
          {:ok, s} -> s
          {:error, cs} -> Repo.rollback(cs)
        end

      case %Usage{}
           |> Usage.changeset(%{
             secret_id: secret.id,
             resource_type: "connection",
             resource_id: connection_id,
             slot: "oauth_tokens",
             created_by_user_id: nil
           })
           |> Repo.insert() do
        {:ok, _} -> :ok
        {:error, cs} -> Repo.rollback(cs)
      end

      _ =
        AuditLog.record_system(%{
          action: "connection.oauth_token_slot_created",
          resource_type: "connection",
          resource_id: connection_id,
          metadata: %{}
        })

      :ok
    end)
    |> case do
      {:ok, :ok} -> :ok
      {:error, _} = err -> err
    end
  end

  # Validates credential payload before the transaction so callers get an early
  # error rather than a confusing connection failure at first use.

  defp validate_credential_secret_payload(
         {:assign_existing, "credentials", secret_id},
         conn_attrs
       ) do
    case SecretStore.get(secret_id) do
      {:ok, secret} ->
        payload = secret.encrypted_value || %{}
        required = required_credential_fields(conn_attrs, payload)
        missing = Enum.filter(required, &blank_credential_value?(Map.get(payload, &1)))
        if missing == [], do: :ok, else: {:error, {:missing_credential_fields, missing}}

      {:error, :not_found} ->
        {:error, {:secret_not_found, secret_id}}
    end
  end

  defp validate_credential_secret_payload({:new_creds, cred_map}, conn_attrs) do
    required = required_credential_fields(conn_attrs, cred_map)
    missing = Enum.filter(required, &blank_credential_value?(Map.get(cred_map, &1)))
    if missing == [], do: :ok, else: {:error, {:missing_credential_fields, missing}}
  end

  defp validate_credential_secret_payload(_, _), do: :ok

  defp required_credential_fields(conn_attrs, cred_map \\ %{}) do
    connector_key =
      Map.get(conn_attrs, "connector_key") || Map.get(conn_attrs, :connector_key)

    settings =
      Map.get(conn_attrs, "settings") || Map.get(conn_attrs, :settings) || %{}

    if is_binary(connector_key) and connector_key != "" do
      BundleRegistry.settings_fields(connector_key)
      |> Enum.filter(fn f ->
        f.required and credential_field?(f) and show_when_matches?(f, settings, cred_map)
      end)
      |> Enum.map(&to_string(&1.key))
    else
      []
    end
  end

  defp credential_field?(%{store: :credentials}), do: true
  defp credential_field?(%{secret: true}), do: true
  defp credential_field?(_), do: false

  defp show_when_matches?(%{show_when: nil}, _settings, _creds), do: true

  defp show_when_matches?(%{show_when: {dep_key, expected_val}}, settings, creds) do
    key_str = to_string(dep_key)
    Map.get(settings, key_str) == expected_val or Map.get(creds, key_str) == expected_val
  end

  defp blank_credential_value?(nil), do: true
  defp blank_credential_value?(""), do: true
  defp blank_credential_value?([]), do: true
  defp blank_credential_value?(_), do: false
end
