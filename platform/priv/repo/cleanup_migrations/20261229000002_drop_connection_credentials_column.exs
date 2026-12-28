defmodule Contexla.Platform.Repo.Migrations.DropConnectionCredentialsColumn do
  use Ecto.Migration

  import Ecto.Query

  @moduledoc """
  Phase 6 cleanup: drops the legacy `connections.credentials` column.

  After Phase 5 migration (20261227000002), all connection credentials live
  in the Secrets domain. The column is retained until Phase 6 to allow rollback
  and verification. This migration checks that every connection with a non-null
  credentials column has a corresponding Secrets usage before dropping the column.

  EXECUTE ONLY AFTER Phase 6 backfill verification passes.
  See docs/operations/secrets-backfill-verification.md.
  """

  def up do
    repo = Contexla.Platform.Repo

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

    alter table(:connections) do
      remove :credentials
    end
  end

  def down do
    raise "Migration 20261229000002 is irreversible"
  end
end
