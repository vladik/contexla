defmodule Contexla.Applications.WebsiteHealth.Repo.Migrations.CreateHealthSlots do
  use Ecto.Migration

  def up do
    create table(:health_slots, primary_key: false, prefix: "contexla_website_health") do
      add :id, :binary_id, primary_key: true, default: fragment("gen_random_uuid()")
      add :monitor_id, references(:monitors, type: :binary_id, on_delete: :delete_all),
        null: false
      # nullable: nil for monitor-level checks (cert_check, dns_check)
      # cert slots use page_id=nil + backend_identity="hostname:443"
      add :page_id, references(:pages, type: :binary_id, on_delete: :delete_all)
      add :instance_id, :binary_id, null: false

      add :operation, :text, null: false
      add :browser_profile_id, :binary_id
      add :session_profile_id, :binary_id
      add :scenario_id, :binary_id
      add :identity_id, :binary_id
      add :location_id, :binary_id
      # "hostname:port" for cert checks; backend instance identifier for multi-backend
      add :backend_identity, :text

      add :health_state, :text, null: false, default: "unknown"
      # Preserved through unknown transitions — unknown does not erase known failure
      add :last_confirmed_verdict, :text

      add :consecutive_failures, :integer, null: false, default: 0
      add :consecutive_successes, :integer, null: false, default: 0

      add :last_check_result_id, :binary_id
      add :execution_cycle_id, :text

      add :last_checked_at, :utc_datetime
      add :last_healthy_at, :utc_datetime
      add :last_failed_at, :utc_datetime
      # Slot becomes unknown when now() > stale_after (missed schedule detection)
      add :stale_after, :utc_datetime

      add :active, :boolean, null: false, default: true
      add :deactivated_at, :utc_datetime
      # "configuration_removed" | "backend_retired" | "monitor_deleted"
      add :deactivation_reason, :text

      timestamps(type: :utc_datetime)
    end

    create index(:health_slots, [:monitor_id], prefix: "contexla_website_health")
    create index(:health_slots, [:page_id], prefix: "contexla_website_health")
    create index(:health_slots, [:instance_id, :health_state], prefix: "contexla_website_health")
    create index(:health_slots, [:active, :stale_after], prefix: "contexla_website_health",
             where: "active = true AND stale_after IS NOT NULL")

    # Uniqueness across all execution dimensions.
    # NULLS NOT DISTINCT: multiple NULL values in the same column are treated as equal,
    # making (monitor_id, nil, "http_check", nil, nil, nil, nil, nil, nil) unique.
    # Requires PostgreSQL 15+. On older versions, use sentinel UUIDs or empty strings.
    execute """
    CREATE UNIQUE INDEX health_slots_slot_uniq
    ON contexla_website_health.health_slots (
      monitor_id,
      page_id,
      operation,
      browser_profile_id,
      session_profile_id,
      scenario_id,
      identity_id,
      location_id,
      backend_identity
    ) NULLS NOT DISTINCT
    """
  end

  def down do
    drop table(:health_slots, prefix: "contexla_website_health")
  end
end
