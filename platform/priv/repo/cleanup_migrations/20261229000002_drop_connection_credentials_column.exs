defmodule Contexla.Platform.Repo.Migrations.DropConnectionCredentialsColumn do
  use Ecto.Migration

  import Ecto.Query

  @moduledoc """
  Phase 6 cleanup: drops the legacy `connections.credentials` column.

  After Phase 5 migration (20261227000002), all connection credentials live
  in the Secrets domain. The column is retained until Phase 6 to allow rollback
  and verification.

  Guards:
  1. No connection may have non-empty static credential fields in the legacy
     column without a Secrets 'credentials' slot, AND no OAuth-only connection
     may lack a Secrets 'oauth_client' slot. Anonymous connections (empty or
     token-only legacy maps) are explicitly allowed to have no Secrets entry.
  2. No connection may have a disabled 'credentials' Secret. A disabled Secret
     causes a hard error at dispatch (fail-closed policy), so cleanup must not
     run while disabled Secrets are outstanding.
  3. No connection may have a disabled 'oauth_client' Secret. Same reasoning.

  EXECUTE ONLY AFTER Phase 6 backfill verification passes.
  See docs/operations/secrets-backfill-verification.md.
  """

  # Static credential fields that belong in the 'credentials' Secrets slot.
  # Empty maps and maps containing only OAuth client or token fields are
  # legitimate anonymous or OAuth-only connections — no 'credentials' slot
  # is required for them.
  @static_cred_fields ~w(
    auth_type token
    username password
    header_name header_value
    param_name param_value
    signing_secret
    access_key_id secret_access_key sas_token
  )

  @oauth_client_fields ~w(oauth2_client_secret)

  defmodule MigrationConnection do
    @moduledoc false
    use Ecto.Schema
    @primary_key {:id, :binary_id, autogenerate: false}

    schema "connections" do
      field(:credentials, Contexla.Platform.Secrets.EncryptedMap)
    end
  end

  def up do
    # Key must be loaded for EncryptedMap decryption during guard evaluation.
    Contexla.Platform.Secrets.EncryptionKey.ensure_loaded!()

    repo = Contexla.Platform.Repo

    # Guard 1: unprotected credentials — classified by what the legacy map contains.
    # Decrypt each connection's credentials column to distinguish:
    #   - Empty map              → anonymous connection, no Secrets expected, skip
    #   - Only token fields      → ephemeral OAuth tokens, no static Secrets expected, skip
    #   - Has oauth_client fields → OAuth-only connection, must have 'oauth_client' slot
    #   - Has static cred fields  → must have 'credentials' slot
    connections = repo.all(MigrationConnection)

    problems =
      Enum.flat_map(connections, fn conn ->
        creds = conn.credentials || %{}
        static = Map.take(creds, @static_cred_fields) |> Map.reject(fn {_, v} -> is_nil(v) end)
        oauth_client = Map.take(creds, @oauth_client_fields) |> Map.reject(fn {_, v} -> is_nil(v) end)

        cond do
          map_size(creds) == 0 ->
            []

          map_size(static) > 0 and not slot_exists?(repo, conn.id, "credentials") ->
            [{conn.id, :missing_credentials_slot}]

          map_size(oauth_client) > 0 and not slot_exists?(repo, conn.id, "oauth_client") ->
            [{conn.id, :missing_oauth_client_slot}]

          true ->
            []
        end
      end)

    if length(problems) > 0 do
      lines =
        Enum.map_join(problems, "\n", fn {id, reason} -> "  #{id}: #{reason}" end)

      raise """
      DropConnectionCredentialsColumn aborted: #{length(problems)} connections have
      credentials in the legacy column without the expected Secrets entry:
      #{lines}

      Re-run migration 20261227000002 or manually assign Secrets for each listed
      connection before executing this cleanup migration.
      """
    end

    # Guard 2: disabled credentials Secrets
    disabled_credentials =
      repo.all(
        from c in "connections",
          join: su in "secret_usages",
          on:
            su.resource_kind == "connection" and
              su.resource_id == type(c.id, :string) and
              su.slot == "credentials",
          join: s in "secrets",
          on: s.id == su.secret_id,
          where: not is_nil(s.disabled_at),
          select: c.id
      )

    if length(disabled_credentials) > 0 do
      ids = Enum.join(disabled_credentials, ", ")

      raise """
      DropConnectionCredentialsColumn aborted: #{length(disabled_credentials)} connections have
      a disabled 'credentials' Secret. These connections would fail at first use after cleanup.
      Connection IDs: #{ids}

      Re-enable or reassign a valid Secret for each listed connection, or accept that those
      connections will be permanently unavailable, before executing this cleanup migration.
      """
    end

    # Guard 3: disabled oauth_client Secrets
    disabled_oauth_client =
      repo.all(
        from c in "connections",
          join: su in "secret_usages",
          on:
            su.resource_kind == "connection" and
              su.resource_id == type(c.id, :string) and
              su.slot == "oauth_client",
          join: s in "secrets",
          on: s.id == su.secret_id,
          where: not is_nil(s.disabled_at),
          select: c.id
      )

    if length(disabled_oauth_client) > 0 do
      ids = Enum.join(disabled_oauth_client, ", ")

      raise """
      DropConnectionCredentialsColumn aborted: #{length(disabled_oauth_client)} connections have
      a disabled 'oauth_client' Secret. These connections would fail OAuth2 flows after cleanup.
      Connection IDs: #{ids}

      Re-enable or reassign a valid Secret for each listed connection before executing this
      cleanup migration.
      """
    end

    alter table(:connections) do
      remove :credentials
    end
  end

  def down do
    raise "Migration 20261229000002 is irreversible"
  end

  defp slot_exists?(repo, connection_id, slot) do
    repo.exists?(
      from su in "secret_usages",
        where:
          su.resource_kind == "connection" and
            su.resource_id == type(^connection_id, :string) and
            su.slot == ^slot
    )
  end
end
