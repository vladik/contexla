defmodule Contexla.Applications.WebsiteHealth.Repo.Migrations.CheckResultsPhase1 do
  use Ecto.Migration

  def change do
    alter table(:check_results, prefix: "contexla_website_health") do
      add :ssl_expiry_date, :utc_datetime
    end
  end
end
