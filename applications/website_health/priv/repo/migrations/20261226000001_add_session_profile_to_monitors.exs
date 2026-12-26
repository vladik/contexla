defmodule Contexla.Applications.WebsiteHealth.Repo.Migrations.AddSessionProfileToMonitors do
  use Ecto.Migration

  def change do
    alter table(:monitors, prefix: "contexla_website_health") do
      add :session_profile_id, :binary_id
    end
  end
end
