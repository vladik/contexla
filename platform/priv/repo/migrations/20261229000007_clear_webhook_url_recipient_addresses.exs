defmodule Contexla.Platform.Repo.Migrations.ClearWebhookUrlRecipientAddresses do
  use Ecto.Migration

  import Ecto.Query

  @doc """
  Clears the `address` column for `webhook_url` notification recipients.

  After migration 20261228000002, webhook_url recipients' endpoint addresses
  are stored in the Secrets domain (slot = 'address'). The `address` column
  for these rows still contains the original URL, which may include API keys
  or tokens in the path or query string. This migration replaces those values
  with a placeholder so the column no longer holds sensitive data at rest.

  Guards:
  - Aborts if any webhook_url recipient still has a real address in the column
    but no corresponding 'address' Secrets slot. Clearing such rows would
    permanently destroy the endpoint URL with no way to recover it.

  Email recipients are not affected — their `address` column contains only
  an email address and must be preserved.
  """
  def up do
    repo = Contexla.Platform.Repo

    unmigrated =
      repo.all(
        from(r in "notification_recipients",
          left_join: su in "secret_usages",
          on:
            su.resource_kind == "notification_recipient" and
              su.resource_id == type(r.id, :string) and
              su.slot == "address",
          where:
            r.channel == "webhook_url" and
              not is_nil(r.address) and
              not like(r.address, "https://secured.local/%") and
              is_nil(su.id),
          select: type(r.id, :string)
        )
      )

    if length(unmigrated) > 0 do
      ids = Enum.join(unmigrated, ", ")

      raise """
      ClearWebhookUrlRecipientAddresses aborted: #{length(unmigrated)} webhook_url recipients
      have an address in the plaintext column but no corresponding Secrets 'address' entry.
      Clearing them now would permanently destroy those endpoint URLs.
      Recipient IDs: #{ids}

      Re-run migration 20261228000002 or manually create Secrets entries for each listed
      recipient before executing this cleanup migration.
      """
    end

    execute("""
    UPDATE notification_recipients nr
    SET address = 'https://secured.local/migrated'
    FROM secret_usages su
    WHERE nr.channel = 'webhook_url'
      AND nr.address IS NOT NULL
      AND nr.address NOT LIKE 'https://secured.local/%'
      AND su.resource_kind = 'notification_recipient'
      AND su.resource_id = nr.id::text
      AND su.slot = 'address'
    """)
  end

  def down do
    # Irreversible: original webhook URLs cannot be reconstructed from Secrets
    # without decryption, which a migration should not perform.
    :ok
  end
end
