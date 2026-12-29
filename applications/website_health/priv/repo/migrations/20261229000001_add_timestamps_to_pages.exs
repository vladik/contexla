defmodule Contexla.Applications.WebsiteHealth.Repo.Migrations.AddTimestampsToPages do
  use Ecto.Migration

  def change do
    alter table(:pages, prefix: "contexla_website_health") do
      add :last_checked_at, :utc_datetime
      add :last_healthy_at, :utc_datetime
    end
  end
end
