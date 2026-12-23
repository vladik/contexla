defmodule Contexla.Platform.Repo.Migrations.AddUniqueIndexToNotificationRecipients do
  use Ecto.Migration

  def change do
    create unique_index(:notification_recipients, [:group_id, :channel, :address])
  end
end
