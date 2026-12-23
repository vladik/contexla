defmodule Contexla.Platform.Repo.Migrations.AddSigningSecretToNotificationRecipients do
  use Ecto.Migration

  def change do
    alter table(:notification_recipients) do
      add :signing_secret, :text
      add :signing_prefix, :string
    end

    execute(
      "DELETE FROM platform_settings WHERE key = 'notification_webhook_secret'",
      "SELECT 1"
    )
  end
end
