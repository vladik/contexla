defmodule Contexla.Platform.Repo.Migrations.MigrateConnectionCredentials do
  use Ecto.Migration

  import Ecto.Query

  require Logger

  alias Contexla.Platform.Repo
  alias Contexla.Platform.Secrets.Secret
  alias __MODULE__.MigrationUsage, as: Usage

  # Migration-local Usage schema: hardcodes resource_kind field so this migration
  # stays compatible with the original DB column even after the rename migration runs.
  defmodule MigrationUsage do
    @moduledoc false
    use Ecto.Schema
    import Ecto.Changeset

    @primary_key {:id, :binary_id, autogenerate: true}
    @foreign_key_type :binary_id

    schema "secret_usages" do
      field(:secret_id, :binary_id)
      field(:resource_kind, :string)
      field(:resource_id, :string)
      field(:slot, :string)
      timestamps(type: :utc_datetime, updated_at: false)
    end

    def changeset(usage, attrs) do
      usage
      |> cast(attrs, [:secret_id, :resource_kind, :resource_id, :slot])
      |> validate_required([:secret_id, :resource_kind, :resource_id, :slot])
      |> unique_constraint([:resource_kind, :resource_id, :slot])
    end
  end

  # Local migration schema that reads the credentials column even after the
  # runtime Connection schema makes it virtual. Never import the runtime
  # Connection struct here — the two must stay decoupled.
  defmodule MigrationConnection do
    @moduledoc false
    use Ecto.Schema
    @primary_key {:id, :binary_id, autogenerate: false}
    schema "connections" do
      field(:name, :string)
      field(:credentials, Contexla.Platform.Secrets.EncryptedMap)
    end
  end

  @credential_field_names ~w(
    auth_type token
    username password
    header_name header_value
    param_name param_value
    signing_secret
    access_key_id secret_access_key sas_token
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
    connections = Repo.all(MigrationConnection)

    {ok_count, failed_ids} =
      Enum.reduce(connections, {0, []}, fn connection, {ok, failed} ->
        creds = connection.credentials || %{}

        if map_size(creds) > 0 do
          case migrate_one(connection, creds) do
            :ok ->
              {ok + 1, failed}

            {:error, reason} ->
              Logger.error(
                "MigrateConnectionCredentials: failed for #{connection.id}: #{inspect(reason)}"
              )

              case create_disabled_credentials_sentinel(connection.id) do
                :ok ->
                  {ok, [connection.id | failed]}

                :error ->
                  raise "MigrateConnectionCredentials: sentinel creation failed for " <>
                          "#{connection.id}. The connection would have no credentials slot " <>
                          "and fall through to anonymous execution. Inspect the database and " <>
                          "re-run the migration after resolving the issue."
              end
          end
        else
          {ok + 1, failed}
        end
      end)

    if failed_ids != [] do
      Logger.error(
        "MigrateConnectionCredentials: #{length(failed_ids)} connections could not be migrated: " <>
          Enum.join(failed_ids, ", ") <>
          ". These connections will have no credentials slot and will fail auth. " <>
          "Re-run the migration or reassign credentials manually."
      )
    end

    Logger.info(
      "MigrateConnectionCredentials: migrated #{ok_count} connections, #{length(failed_ids)} failed"
    )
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

    unknown_fields =
      Map.drop(creds, @credential_field_names ++ @oauth_client_fields ++ @oauth_token_fields)

    if map_size(unknown_fields) > 0 do
      Logger.error(
        "MigrateConnectionCredentials: connection #{connection.id} has unrecognised credential fields " <>
          "#{inspect(Map.keys(unknown_fields))} — aborting migration for this connection"
      )

      {:error, {:unknown_credential_fields, Map.keys(unknown_fields)}}
    else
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
        {:ok, :ok} -> :ok
        {:error, reason} -> {:error, reason}
      end
    end
  end

  defp slot_exists?(resource_kind, resource_id, slot) do
    Repo.exists?(
      from(u in Usage,
        where:
          u.resource_kind == ^resource_kind and
            u.resource_id == ^resource_id and
            u.slot == ^slot
      )
    )
  end

  # Creates a disabled placeholder Secret and assigns it to the credentials slot
  # for connections whose credentials could not be migrated. This ensures the
  # gateway fails closed ({:error, :disabled}) instead of treating the
  # connection as anonymous after a failed migration.
  defp create_disabled_credentials_sentinel(connection_id) do
    suffix = System.unique_integer([:positive, :monotonic])
    secret_name = "conn-#{connection_id}-credentials-failed-#{suffix}"

    result =
      Repo.transaction(fn ->
        secret =
          case %Secret{}
               |> Secret.create_changeset(%{name: secret_name, created_by_user_id: nil}, %{})
               |> Repo.insert() do
            {:ok, s} -> s
            {:error, cs} -> Repo.rollback({:sentinel_create_failed, cs})
          end

        secret =
          case secret
               |> Ecto.Changeset.change(disabled_at: DateTime.utc_now(:second))
               |> Repo.update() do
            {:ok, s} -> s
            {:error, cs} -> Repo.rollback({:sentinel_disable_failed, cs})
          end

        case %Usage{}
             |> Usage.changeset(%{
               secret_id: secret.id,
               resource_kind: "connection",
               resource_id: connection_id,
               slot: "credentials",
               created_by_user_id: nil
             })
             |> Repo.insert() do
          {:ok, _} -> :ok
          {:error, cs} -> Repo.rollback({:sentinel_usage_failed, cs})
        end
      end)

    case result do
      {:ok, :ok} ->
        :ok

      {:error, reason} ->
        Logger.error(
          "MigrateConnectionCredentials: could not create disabled sentinel for #{connection_id}: #{inspect(reason)}"
        )

        :error
    end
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
