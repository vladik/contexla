defmodule Contexla.Applications.WebsiteHealth.Repo.Migrations.AddCheckRulesAndLocation do
  use Ecto.Migration

  def up do
    alter table(:pages, prefix: "contexla_website_health") do
      add :rules, :jsonb, null: false, default: "[]"
      add :location, :text
    end

    alter table(:check_results, prefix: "contexla_website_health") do
      add :assertion_results, :jsonb, null: false, default: "[]"
    end
  end

  def down do
    alter table(:check_results, prefix: "contexla_website_health") do
      remove :assertion_results
    end

    alter table(:pages, prefix: "contexla_website_health") do
      remove :rules
      remove :location
    end
  end
end
