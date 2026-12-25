defmodule Contexla.Applications.WebsiteHealth.Repo.Migrations.CreateScheduledOperations do
  use Ecto.Migration

  def up do
    create table(:scheduled_operations, primary_key: false, prefix: "contexla_website_health") do
      add :id, :binary_id, primary_key: true, default: fragment("gen_random_uuid()")
      add :monitor_id, references(:monitors, type: :binary_id, on_delete: :delete_all), null: false
      add :instance_id, :binary_id, null: false

      # http_check | inspect_certificate | resolve_dns | check_domain_expiry
      add :operation_type, :text, null: false

      add :cron_expression, :text
      # skip | queue | allow
      add :overlap_policy, :text, null: false, default: "skip"
      add :queue_timeout_seconds, :integer, default: 300

      add :enabled, :boolean, null: false, default: true
      add :paused, :boolean, null: false, default: false

      add :last_triggered_at, :utc_datetime
      add :next_scheduled_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create index(:scheduled_operations, [:monitor_id], prefix: "contexla_website_health")
    create index(:scheduled_operations, [:instance_id, :enabled], prefix: "contexla_website_health")
    create unique_index(:scheduled_operations, [:monitor_id, :operation_type],
             prefix: "contexla_website_health")
  end

  def down do
    drop table(:scheduled_operations, prefix: "contexla_website_health")
  end
end
