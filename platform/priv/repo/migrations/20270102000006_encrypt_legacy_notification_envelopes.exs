defmodule Contexla.Platform.Repo.Migrations.EncryptLegacyNotificationEnvelopes do
  use Ecto.Migration

  def change do
    alter table(:notification_events) do
      add :legacy_payload, :text
    end
  end
end
