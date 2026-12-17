defmodule Contexla.Applications.WebsiteHealth.Repo.Migrations.ExtendWebsiteHealthTables do
  use Ecto.Migration

  def up do
    alter table(:pages, prefix: "contexla_website_health") do
      add :url, :text
    end

    create table(:runs, primary_key: false, prefix: "contexla_website_health") do
      add :id, :binary_id, primary_key: true, default: fragment("gen_random_uuid()")
      add :instance_id, :binary_id, null: false
      add :actor_id, :text, null: false
      add :status, :text, null: false, default: "queued"
      add :steps, :map, default: %{}
      add :jobs_total, :integer
      add :jobs_completed, :integer, default: 0
      add :summary, :map
      add :started_at, :utc_datetime
      add :completed_at, :utc_datetime
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:runs, [:instance_id, :inserted_at], prefix: "contexla_website_health")

    alter table(:check_results, prefix: "contexla_website_health") do
      add :run_id, :binary_id, null: true
      add :profile_name, :text
      add :url, :text
      add :accessibility_violations_count, :integer
      add :broken_links_count, :integer
      add :console_errors_present, :boolean
      add :screenshot_s3_key, :text
      add :partial, :boolean, default: false
    end
  end

  def down do
    alter table(:check_results, prefix: "contexla_website_health") do
      remove :run_id
      remove :profile_name
      remove :url
      remove :accessibility_violations_count
      remove :broken_links_count
      remove :console_errors_present
      remove :screenshot_s3_key
      remove :partial
    end

    drop table(:runs, prefix: "contexla_website_health")

    alter table(:pages, prefix: "contexla_website_health") do
      remove :url
    end
  end
end
