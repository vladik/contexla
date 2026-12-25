defmodule Contexla.Applications.WebsiteHealth.Repo.Migrations.UpgradeCheckResults do
  use Ecto.Migration

  def change do
    alter table(:check_results, prefix: "contexla_website_health") do
      # New semantic health verdict (replaces old :status over time)
      # Values: healthy | degraded | failed | unknown
      add :health_verdict, :text

      # What kind of check produced this result
      add :check_mode, :text
      # Which operation type (e.g. "browser_check", "http_check", "cert_check")
      add :operation, :text

      # How the execution concluded, independent of health verdict
      # Values: completed | target_timeout | worker_crashed | worker_unavailable |
      #         cancelled | request_blocked | queue_timeout
      add :execution_status, :text

      # Execution dimensions
      add :browser_profile_id, :binary_id
      add :session_profile_id, :binary_id
      add :scenario_id, :binary_id
      add :location_id, :binary_id
      add :worker_id, :text
      add :backend_identity, :text
      add :identity_id, :binary_id
      add :attempt_number, :integer, default: 1

      # Idempotency key: same execution_cycle_id = same result, skip re-processing
      add :execution_cycle_id, :text
      # Reference to the tool invocation that produced this result
      add :invocation_id, :binary_id

      # Timing breakdown
      add :scheduled_at, :utc_datetime
      add :started_at, :utc_datetime
      add :completed_at, :utc_datetime

      # Snapshot of config and assertions as actually executed
      add :effective_config, :map, default: %{}
    end

    create index(:check_results, [:execution_cycle_id], prefix: "contexla_website_health",
             where: "execution_cycle_id IS NOT NULL")
  end
end
