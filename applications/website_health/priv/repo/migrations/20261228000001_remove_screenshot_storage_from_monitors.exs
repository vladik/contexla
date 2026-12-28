defmodule Contexla.Applications.WebsiteHealth.Repo.Migrations.RemoveScreenshotStorageFromMonitors do
  use Ecto.Migration

  def change do
    alter table(:monitors, prefix: "contexla_website_health") do
      remove :screenshot_storage_connection_id, :string
    end
  end
end
