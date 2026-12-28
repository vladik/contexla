defmodule Contexla.Platform.Repo.Migrations.DropNotificationRecipientLegacyColumns do
  use Ecto.Migration

  import Ecto.Query

  @moduledoc """
  Phase 6 cleanup: drops the legacy `notification_recipients.signing_secret` column.

  After Phase 5 migration (20261228000001), webhook recipient signing secrets
  live in the Secrets domain. This migration verifies that every webhook_url
  recipient with a non-null signing_secret in the legacy column has a
  corresponding Secrets usage before dropping it.

  NOTE: `notification_recipients.address` is NOT dropped here. Email recipients
  store their email address in that column and there is no Secrets-domain
  equivalent. Only `signing_secret` is removed.

  EXECUTE ONLY AFTER Phase 6 backfill verification passes.
  See docs/operations/secrets-backfill-verification.md.
  """

  def up do
    repo = Contexla.Platform.Repo

    unprotected_signing =
      repo.all(
        from r in "notification_recipients",
          left_join: su in "secret_usages",
          on:
            su.resource_kind == "notification_recipient" and
              su.resource_id == type(r.id, :string) and
              su.slot == "signing_secret",
          where: r.channel == "webhook_url" and not is_nil(r.signing_secret) and is_nil(su.id),
          select: r.id
      )

    if length(unprotected_signing) > 0 do
      ids = Enum.join(unprotected_signing, ", ")

      raise """
      DropNotificationRecipientLegacyColumns aborted: #{length(unprotected_signing)}
      webhook_url recipients have a signing secret in the legacy column without a Secrets
      entry (including disabled sentinel). Recipient IDs: #{ids}

      Re-run migration 20261228000001 or manually create a disabled sentinel for each
      listed recipient before executing this cleanup migration.
      """
    end

    alter table(:notification_recipients) do
      remove :signing_secret
    end
  end

  def down do
    raise "Migration 20261229000004 is irreversible"
  end
end
