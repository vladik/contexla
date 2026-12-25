defmodule Contexla.Applications.WebsiteHealth.Repo.Migrations.AddMonitors do
  use Ecto.Migration

  def up do
    # 1. Create monitors table
    create table(:monitors, primary_key: false, prefix: "contexla_website_health") do
      add :id, :binary_id, primary_key: true, default: fragment("gen_random_uuid()")
      add :instance_id, :binary_id, null: false
      add :name, :text, null: false
      add :base_url, :text, null: false, default: ""
      add :connection_id, :text
      add :view_profiles, {:array, :text}, null: false, default: fragment("ARRAY['desktop']::text[]")
      add :collect, {:array, :text}, null: false, default: fragment("ARRAY['screenshot','inspect_links','console_errors']::text[]")
      add :global_rules, :jsonb, null: false, default: "[]"
      add :screenshot_storage_connection_id, :text
      add :screenshot_storage_when, :text, default: "always"
      add :location, :text
      add :notification_group_id, :text
      add :view_profile_configs, :jsonb, null: false, default: "{}"
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:monitors, [:instance_id], prefix: "contexla_website_health")

    # 2. Add monitor_id to pages (nullable during migration)
    alter table(:pages, prefix: "contexla_website_health") do
      add :monitor_id, :binary_id
    end

    # 3. Data migration: create one default Monitor per instance using the first page's connection_id
    execute """
    INSERT INTO contexla_website_health.monitors
      (id, instance_id, name, base_url, connection_id, view_profiles, collect, global_rules, view_profile_configs, inserted_at)
    SELECT
      gen_random_uuid(),
      p.instance_id,
      'Default Monitor',
      '',
      p.connection_id,
      ARRAY['desktop']::text[],
      ARRAY['screenshot','inspect_links','console_errors']::text[],
      '[]'::jsonb,
      '{}'::jsonb,
      now()
    FROM (
      SELECT DISTINCT ON (instance_id) instance_id, connection_id
      FROM contexla_website_health.pages
      ORDER BY instance_id, inserted_at ASC
    ) p
    """

    # 4. Assign existing pages to their instance's default monitor
    execute """
    UPDATE contexla_website_health.pages p
    SET monitor_id = m.id
    FROM contexla_website_health.monitors m
    WHERE p.instance_id = m.instance_id
    """

    # 5. Make monitor_id NOT NULL and drop connection_id from pages
    alter table(:pages, prefix: "contexla_website_health") do
      modify :monitor_id, :binary_id, null: false
      remove :connection_id
    end

    create index(:pages, [:monitor_id], prefix: "contexla_website_health")

    # 6. Add monitor_id to runs
    alter table(:runs, prefix: "contexla_website_health") do
      add :monitor_id, :binary_id
    end

    create index(:runs, [:monitor_id, :inserted_at], prefix: "contexla_website_health")

    # 7. Add monitor_id to check_results
    alter table(:check_results, prefix: "contexla_website_health") do
      add :monitor_id, :binary_id
    end

    create index(:check_results, [:monitor_id, :checked_at], prefix: "contexla_website_health")
  end

  def down do
    alter table(:check_results, prefix: "contexla_website_health") do
      remove :monitor_id
    end

    alter table(:runs, prefix: "contexla_website_health") do
      remove :monitor_id
    end

    alter table(:pages, prefix: "contexla_website_health") do
      add :connection_id, :text, null: false, default: ""
      remove :monitor_id
    end

    drop table(:monitors, prefix: "contexla_website_health")
  end
end
