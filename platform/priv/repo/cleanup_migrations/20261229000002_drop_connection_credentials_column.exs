defmodule Contexla.Platform.Repo.Migrations.DropConnectionCredentialsColumn do
  use Ecto.Migration

  import Ecto.Query

  @moduledoc """
  Phase 6 cleanup: drops the legacy `connections.credentials` column.

  After Phase 5 migration (20261227000002), all connection credentials live
  in the Secrets domain. The column is retained until Phase 6 to allow rollback
  and verification.

  Guards:
  1. No connection with a non-null credentials column may lack a Secrets usage
     for the 'credentials' slot. Connections with auth_type = 'none' have a
     credentials column value that is an empty encrypted map (not NULL) — they
     are expected to have a Secrets entry with minimal payload and are NOT treated
     as anonymous.
  2. No connection may have a disabled 'credentials' Secret. A disabled Secret
     causes a hard error at dispatch (fail-closed policy), so cleanup must not
     run while disabled Secrets are outstanding.
  3. No connection may have a disabled 'oauth_client' Secret. Same reasoning.

  EXECUTE ONLY AFTER Phase 6 backfill verification passes.
  See docs/operations/secrets-backfill-verification.md.
  """

  def up do
    repo = Contexla.Platform.Repo

    # Guard 1: unprotected credentials (non-null column, no Secrets entry)
    unprotected =
      repo.all(
        from c in "connections",
          left_join: su in "secret_usages",
          on:
            su.resource_kind == "connection" and
              su.resource_id == type(c.id, :string) and
              su.slot == "credentials",
          where: not is_nil(c.credentials) and is_nil(su.id),
          select: c.id
      )

    if length(unprotected) > 0 do
      ids = Enum.join(unprotected, ", ")

      raise """
      DropConnectionCredentialsColumn aborted: #{length(unprotected)} connections have
      credentials in the legacy column without a corresponding Secrets entry.
      Connection IDs: #{ids}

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
end
