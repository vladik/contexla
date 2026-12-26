defmodule Contexla.Applications.WebsiteHealth.Repo.Migrations.Phase0Cleanup do
  use Ecto.Migration

  def up do
    # monitors: drop legacy columns superseded by JSONB policies and browser_profile_ids
    alter table(:monitors, prefix: "contexla_website_health") do
      remove :view_profiles
      remove :collect
      remove :global_rules
      remove :screenshot_storage_connection_id
      remove :screenshot_storage_when
      remove :location
      remove :notification_group_id
      remove :view_profile_configs
    end

    # pages: replace old rules (text array) + location (text) with typed equivalents
    alter table(:pages, prefix: "contexla_website_health") do
      remove :rules
      remove :location
      add :location_id, :binary_id
    end

    # check_results: add evidence + health_slot_id; drop all pre-v5 observation columns
    alter table(:check_results, prefix: "contexla_website_health") do
      add :health_slot_id, :binary_id
      add :evidence, :map, null: false, default: %{}

      remove :status
      remove :error
      remove :profile_name
      remove :url
      remove :assertion_results
      remove :accessibility_violations_count
      remove :broken_links_count
      remove :console_errors_present
      remove :screenshot_s3_key
      remove :partial
    end

    create index(:check_results, [:health_slot_id],
             prefix: "contexla_website_health",
             where: "health_slot_id IS NOT NULL")
  end

  def down do
    drop index(:check_results, [:health_slot_id], prefix: "contexla_website_health")

    alter table(:check_results, prefix: "contexla_website_health") do
      remove :health_slot_id
      remove :evidence

      add :status, :text, null: false, default: "pending"
      add :error, :text
      add :profile_name, :text
      add :url, :text
      add :assertion_results, :jsonb, null: false, default: "[]"
      add :accessibility_violations_count, :integer
      add :broken_links_count, :integer
      add :console_errors_present, :boolean
      add :screenshot_s3_key, :text
      add :partial, :boolean, default: false
    end

    alter table(:pages, prefix: "contexla_website_health") do
      remove :location_id
      add :rules, :jsonb, null: false, default: "[]"
      add :location, :text
    end

    alter table(:monitors, prefix: "contexla_website_health") do
      add :view_profiles, {:array, :text}, null: false,
        default: fragment("ARRAY['desktop']::text[]")
      add :collect, {:array, :text}, null: false,
        default: fragment("ARRAY['screenshot','inspect_links','console_errors']::text[]")
      add :global_rules, :jsonb, null: false, default: "[]"
      add :screenshot_storage_connection_id, :text
      add :screenshot_storage_when, :text, default: "always"
      add :location, :text
      add :notification_group_id, :text
      add :view_profile_configs, :jsonb, null: false, default: "{}"
    end
  end
end
