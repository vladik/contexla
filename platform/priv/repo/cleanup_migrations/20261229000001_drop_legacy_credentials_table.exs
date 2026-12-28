defmodule Contexla.Platform.Repo.Migrations.DropLegacyCredentialsTable do
  use Ecto.Migration

  import Ecto.Query

  @moduledoc """
  Phase 6 cleanup: drops the legacy `platform_credentials` table.

  This table was the original Credentials domain store, superseded by the
  Secrets domain in Phase 1. Migration 20261227000001 drained all rows into
  Secrets. This migration verifies the drain is complete before dropping.

  EXECUTE ONLY AFTER Phase 6 backfill verification passes.
  See docs/operations/secrets-backfill-verification.md.
  """

  def up do
    remaining = Contexla.Platform.Repo.aggregate("platform_credentials", :count)

    if remaining > 0 do
      raise """
      DropLegacyCredentialsTable aborted: #{remaining} rows remain in platform_credentials.
      Re-run migration 20261227000001 or manually migrate all credential rows to Secrets
      before executing this cleanup migration.
      """
    end

    drop table(:platform_credentials)
  end

  def down do
    raise "Migration 20261229000001 is irreversible"
  end
end
