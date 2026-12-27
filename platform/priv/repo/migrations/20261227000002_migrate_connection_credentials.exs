defmodule Contexla.Platform.Repo.Migrations.MigrateConnectionCredentials do
  use Ecto.Migration

  import Ecto.Query

  require Logger

  alias Contexla.Platform.Repo
  alias Contexla.Platform.Connections.Connection
  alias Contexla.Platform.Secrets.{Secret, Usage}

  @credential_field_names ~w(
    auth_type token
    username password
    header_name header_value
    param_name param_value
    signing_secret
  )

  @oauth_client_fields ~w(oauth2_client_secret)

  @oauth_token_fields ~w(access_token refresh_token token_expires_at token_scope)

  def up do
    # Key must be loaded for EncryptedMap to function during Repo access
    Contexla.Platform.Secrets.EncryptionKey.ensure_loaded!()
    migrate_connection_credentials()
  end

  def down do
    raise "Migration 20261227000002 is irreversible"
  end

  defp migrate_connection_credentials do
    connections = Repo.all(Connection)

    Enum.each(connections, fn connection ->
      creds = connection.credentials || %{}

      if map_size(creds) > 0 do
        migrate_one(connection, creds)
      end
    end)
  end

  defp migrate_one(connection, creds) do
    static_creds =
      creds
      |> Map.take(@credential_field_names)
      |> Map.reject(fn {_, v} -> is_nil(v) or v == "" end)

    oauth_client_creds =
      creds
      |> Map.take(@oauth_client_fields)
      |> Map.reject(fn {_, v} -> is_nil(v) or v == "" end)

    token_state =
      creds
      |> Map.take(@oauth_token_fields)
      |> Map.reject(fn {_, v} -> is_nil(v) end)

    result =
      Repo.transaction(fn ->
        if map_size(static_creds) > 0 and
             not slot_exists?("connection", connection.id, "credentials") do
          create_credentials_slot(connection, static_creds)
        end

        if map_size(oauth_client_creds) > 0 and
             not slot_exists?("connection", connection.id, "oauth_client") do
          create_oauth_client_slot(connection.id, oauth_client_creds)
        end

        if map_size(token_state) > 0 and
             not slot_exists?("connection", connection.id, "oauth_tokens") do
          create_oauth_tokens_slot(connection.id, token_state)
        end

        :ok
      end)

    case result do
      {:ok, :ok} ->
        :ok

      {:error, reason} ->
        Logger.error(
          "MigrateConnectionCredentials: failed for #{connection.id}: #{inspect(reason)}"
        )
    end
  end

  defp slot_exists?(resource_kind, resource_id, slot) do
    Repo.exists?(
      from u in Usage,
        where:
          u.resource_kind == ^resource_kind and
            u.resource_id == ^resource_id and
            u.slot == ^slot
    )
  end

  defp create_credentials_slot(connection, creds) do
    suffix = System.unique_integer([:positive, :monotonic])
    secret_name = "conn-#{connection.id}-credentials-#{suffix}"

    secret =
      case %Secret{}
           |> Secret.create_changeset(%{name: secret_name, created_by_user_id: nil}, creds)
           |> Repo.insert() do
        {:ok, s} -> s
        {:error, cs} -> Repo.rollback(cs)
      end

    case %Usage{}
         |> Usage.changeset(%{
           secret_id: secret.id,
           resource_kind: "connection",
           resource_id: connection.id,
           slot: "credentials",
           created_by_user_id: nil
         })
         |> Repo.insert() do
      {:ok, _} -> :ok
      {:error, cs} -> Repo.rollback(cs)
    end
  end

  defp create_oauth_client_slot(connection_id, creds) do
    secret_name = "conn-#{connection_id}-oauth-client"

    secret =
      case %Secret{}
           |> Secret.create_changeset(%{name: secret_name, created_by_user_id: nil}, creds)
           |> Repo.insert() do
        {:ok, s} -> s
        {:error, cs} -> Repo.rollback(cs)
      end

    case %Usage{}
         |> Usage.changeset(%{
           secret_id: secret.id,
           resource_kind: "connection",
           resource_id: connection_id,
           slot: "oauth_client",
           created_by_user_id: nil
         })
         |> Repo.insert() do
      {:ok, _} -> :ok
      {:error, cs} -> Repo.rollback(cs)
    end
  end

  defp create_oauth_tokens_slot(connection_id, tokens) do
    secret_name = "conn-#{connection_id}-oauth-tokens"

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
           resource_kind: "connection",
           resource_id: connection_id,
           slot: "oauth_tokens",
           created_by_user_id: nil
         })
         |> Repo.insert() do
      {:ok, _} -> :ok
      {:error, cs} -> Repo.rollback(cs)
    end
  end
end
