defmodule Contexla.Applications.WebsiteHealth.Repo.Migrations.AddMonitorPolicies do
  use Ecto.Migration

  def change do
    alter table(:monitors, prefix: "contexla_website_health") do
      # Aggregate health derived from health_slots
      add :health_state, :text
      add :operational_state, :text, null: false, default: "active"

      # Profile references (replaces view_profiles string array over time)
      add :browser_profile_ids, {:array, :binary_id}, null: false, default: fragment("ARRAY[]::uuid[]")
      add :identity_id, :binary_id
      add :routing_profile_id, :binary_id

      # JSONB policy documents — see v5 plan for field definitions
      add :health_policy, :map, null: false, default: %{}
      add :execution_config, :map, null: false, default: %{}
      add :notification_policy, :map, null: false, default: %{}
      add :location_policy, :map, null: false, default: %{}
      add :retry_policy, :map, null: false, default: %{}

      # Typed check definitions (replaces global_rules string array over time)
      add :global_checks, {:array, :map}, null: false, default: fragment("ARRAY[]::jsonb[]")

      add :last_checked_at, :utc_datetime
      add :last_healthy_at, :utc_datetime
      add :last_failed_at, :utc_datetime
    end
  end
end
