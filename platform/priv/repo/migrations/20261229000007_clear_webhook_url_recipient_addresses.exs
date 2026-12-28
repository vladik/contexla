defmodule Contexla.Platform.Repo.Migrations.ClearWebhookUrlRecipientAddresses do
  use Ecto.Migration

  @doc """
  Clears the `address` column for `webhook_url` notification recipients.

  After migration 20261228000001, webhook_url recipients' endpoint addresses
  are stored in the Secrets domain. The `address` column for these rows still
  contains the original URL, which may include API keys or tokens in the path
  or query string. This migration replaces those values with a placeholder so
  the column no longer holds sensitive data at rest.

  Email recipients are not affected — their `address` column contains only
  an email address and must be preserved.
  """
  def up do
    execute("""
    UPDATE notification_recipients
    SET address = 'https://secured.local/migrated'
    WHERE channel = 'webhook_url'
      AND address IS NOT NULL
      AND address NOT LIKE 'https://secured.local/%'
    """)
  end

  def down do
    # Irreversible: original webhook URLs cannot be reconstructed from Secrets
    # without decryption, which a migration should not perform.
    :ok
  end
end
