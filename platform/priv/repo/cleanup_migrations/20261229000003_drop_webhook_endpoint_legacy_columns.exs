defmodule Contexla.Platform.Repo.Migrations.DropWebhookEndpointLegacyColumns do
  use Ecto.Migration

  import Ecto.Query

  @moduledoc """
  Phase 6 cleanup: drops the legacy `webhook_endpoints.url` and
  `webhook_endpoints.signing_secret` columns.

  After Phase 5 migration (20261228000002), real URLs and signing secrets live
  in the Secrets domain. Endpoints created by Phase 5+ code store placeholder
  URLs (`https://secured.local/…`). This migration verifies that:
    1. Every endpoint that has a real URL (not a placeholder) also has a Secrets
       usage for the `url` slot.
    2. Every endpoint that has a non-null signing_secret also has a Secrets
       usage for the `signing_secret` slot.

  EXECUTE ONLY AFTER Phase 6 backfill verification passes.
  See docs/operations/secrets-backfill-verification.md.
  """

  @placeholder_prefix "https://secured.local/"

  def up do
    repo = Contexla.Platform.Repo

    unprotected_urls =
      repo.all(
        from e in "webhook_endpoints",
          left_join: su in "secret_usages",
          on:
            su.resource_type == "webhook_endpoint" and
              su.resource_id == type(e.id, :string) and
              su.slot == "url",
          where: not like(e.url, ^"#{@placeholder_prefix}%") and is_nil(su.id),
          select: e.id
      )

    if length(unprotected_urls) > 0 do
      ids = Enum.join(unprotected_urls, ", ")

      raise """
      DropWebhookEndpointLegacyColumns aborted: #{length(unprotected_urls)} webhook endpoints
      have a real URL in the legacy column without a corresponding Secrets entry.
      Endpoint IDs: #{ids}

      Re-run migration 20261228000002 or manually migrate each listed endpoint's URL
      to Secrets before executing this cleanup migration.
      """
    end

    unprotected_signing =
      repo.all(
        from e in "webhook_endpoints",
          left_join: su in "secret_usages",
          on:
            su.resource_type == "webhook_endpoint" and
              su.resource_id == type(e.id, :string) and
              su.slot == "signing_secret",
          where: not is_nil(e.signing_secret) and is_nil(su.id),
          select: e.id
      )

    if length(unprotected_signing) > 0 do
      ids = Enum.join(unprotected_signing, ", ")

      raise """
      DropWebhookEndpointLegacyColumns aborted: #{length(unprotected_signing)} webhook endpoints
      have a signing secret in the legacy column without a corresponding Secrets entry.
      Endpoint IDs: #{ids}

      Re-run migration 20261228000002 or manually migrate each listed endpoint's signing
      secret to Secrets before executing this cleanup migration.
      """
    end

    alter table(:webhook_endpoints) do
      remove :url
      remove :signing_secret
    end
  end

  def down do
    raise "Migration 20261229000003 is irreversible"
  end
end
