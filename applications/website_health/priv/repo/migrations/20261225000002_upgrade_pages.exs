defmodule Contexla.Applications.WebsiteHealth.Repo.Migrations.UpgradePages do
  use Ecto.Migration

  def change do
    alter table(:pages, prefix: "contexla_website_health") do
      # Derived from health_slots for this page
      add :health_state, :text

      # Typed check definitions (supplement monitor global_checks for this page)
      add :checks, {:array, :map}, null: false, default: fragment("ARRAY[]::jsonb[]")

      # Crawl config — enabled, max_depth, max_urls, link types, patterns, etc.
      add :crawl_config, :map, null: false, default: %{}

      # Profile overrides — nil means inherit from monitor
      add :session_profile_id, :binary_id
      add :identity_id, :binary_id
      add :browser_profile_ids, {:array, :binary_id}
    end
  end
end
