defmodule Contexla.Applications.WebsiteHealth.Repo.Migrations.CreateHealthIssues do
  use Ecto.Migration

  def up do
    create table(:health_issues, primary_key: false, prefix: "contexla_website_health") do
      add :id, :binary_id, primary_key: true, default: fragment("gen_random_uuid()")
      add :monitor_id, references(:monitors, type: :binary_id, on_delete: :delete_all),
        null: false
      add :instance_id, :binary_id, null: false
      # May be nil if the slot was deactivated/deleted
      add :health_slot_id, :binary_id

      # Deterministic hash of: monitor_id + page_id + operation + assertion_type + assertion_id
      # Same fingerprint = same recurring problem class. Never reopen a closed issue.
      add :fingerprint, :text, null: false

      # category: assertion | ssl | network | dns | timeout | worker | performance
      add :category, :text, null: false
      # severity: critical | warning
      add :severity, :text, null: false
      # status: open | recovered | configuration_removed
      add :status, :text, null: false, default: "open"
      add :closure_reason, :text

      add :first_observed_at, :utc_datetime, null: false
      add :confirmed_at, :utc_datetime
      add :last_failed_at, :utc_datetime
      add :recovered_at, :utc_datetime

      # context jsonb contains:
      #   schema_version, contributing_slot_ids, recovered_slot_ids,
      #   affected_pages, affected_locations, affected_backends, affected_profiles,
      #   failure_reason, sample_check_result_id
      add :context, :map, null: false, default: %{}

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:health_issues, [:monitor_id, :status], prefix: "contexla_website_health")
    create index(:health_issues, [:instance_id, :status], prefix: "contexla_website_health")
    create index(:health_issues, [:health_slot_id], prefix: "contexla_website_health")

    # Enforce one open issue per fingerprint per monitor
    execute """
    CREATE UNIQUE INDEX health_issues_open_uniq
    ON contexla_website_health.health_issues (monitor_id, fingerprint)
    WHERE status = 'open'
    """
  end

  def down do
    drop table(:health_issues, prefix: "contexla_website_health")
  end
end
