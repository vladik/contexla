defmodule Contexla.Platform.Repo.Migrations.NullifyWebhookEndpointLegacyColumns do
  use Ecto.Migration

  @moduledoc """
  Makes `webhook_endpoints.url` and `webhook_endpoints.signing_secret` nullable.

  Both columns previously carried NOT NULL constraints. After Phase 5 migration
  (20261228000002), real values live exclusively in the Secrets domain. The Ecto
  schema no longer references these columns, so new rows no longer write them.
  Dropping NOT NULL allows Ecto to omit these columns in INSERT statements while
  the columns still exist pending the Phase 6 final cleanup.

  The cleanup migration (priv/repo/cleanup_migrations/20261229000003) drops the
  columns entirely after backfill verification passes.
  """

  def up do
    alter table(:webhook_endpoints) do
      modify :url, :string, null: true
      modify :signing_secret, :text, null: true
    end
  end

  def down do
    alter table(:webhook_endpoints) do
      modify :url, :string, null: false
      modify :signing_secret, :text, null: false
    end
  end
end
