defmodule Contexla.Applications.WebsiteHealth.Repo.Migrations.AddScreenshotStorageToMonitors do
  use Ecto.Migration

  def up do
    alter table(:monitors, prefix: "contexla_website_health") do
      add :screenshot_storage_connection_id, :text
    end
  end

  def down do
    alter table(:monitors, prefix: "contexla_website_health") do
      remove :screenshot_storage_connection_id
    end
  end
end
