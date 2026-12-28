defmodule Contexla.Platform.Repo.Migrations.DropNotificationRecipientLegacyColumns do
  use Ecto.Migration

  import Ecto.Query

  @moduledoc """
  Phase 6 cleanup: drops the legacy `notification_recipients.address` and
  `notification_recipients.signing_secret` columns for webhook_url recipients.

  After Phase 5 migration (20261228000002), webhook recipient addresses and
  signing secrets live in the Secrets domain. This migration verifies:
    1. Every webhook_url recipient with a non-null address has a Secrets usage
       for the `address` slot.
    2. Every webhook_url recipient with a non-null signing_secret has a Secrets
       usage for the `signing_secret` slot (or a disabled sentinel).

  EXECUTE ONLY AFTER Phase 6 backfill verification passes.
  See docs/operations/secrets-backfill-verification.md.
  """

  def up do
    repo = Contexla.Platform.Repo

    unprotected_addresses =
      repo.all(
        from r in "notification_recipients",
          left_join: su in "secret_usages",
          on:
            su.resource_kind == "notification_recipient" and su.resource_id == r.id and
              su.slot == "address",
          where: r.channel == "webhook_url" and not is_nil(r.address) and is_nil(su.id),
          select: r.id
      )

    if length(unprotected_addresses) > 0 do
      ids = Enum.join(unprotected_addresses, ", ")

      raise """
      DropNotificationRecipientLegacyColumns aborted: #{length(unprotected_addresses)}
      webhook_url recipients have an address in the legacy column without a Secrets entry.
      Recipient IDs: #{ids}

      Re-run migration 20261228000002 or manually migrate each listed recipient's address
      to Secrets before executing this cleanup migration.
      """
    end

    unprotected_signing =
      repo.all(
        from r in "notification_recipients",
          left_join: su in "secret_usages",
          on:
            su.resource_kind == "notification_recipient" and su.resource_id == r.id and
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

      Re-run migration 20261228000002 or manually create a disabled sentinel for each
      listed recipient before executing this cleanup migration.
      """
    end

    alter table(:notification_recipients) do
      remove :signing_secret
      remove :address
    end
  end

  def down do
    raise "Migration 20261229000004 is irreversible"
  end
end
