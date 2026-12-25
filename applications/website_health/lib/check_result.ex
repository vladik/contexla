defmodule Contexla.Applications.WebsiteHealth.CheckResult do
  use Ecto.Schema
  import Ecto.Changeset

  @schema_prefix "contexla_website_health"
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "check_results" do
    field :page_id, :binary_id
    field :instance_id, :binary_id
    field :monitor_id, :binary_id
    field :run_id, :binary_id

    # Legacy fields — kept for existing workers during Phase 0
    field :profile_name, :string
    field :url, :string
    field :status, Ecto.Enum, values: [:healthy, :failing]
    field :response_time_ms, :integer
    field :error, :string
    field :accessibility_violations_count, :integer
    field :broken_links_count, :integer
    field :console_errors_present, :boolean
    field :screenshot_s3_key, :string
    field :partial, :boolean, default: false
    field :assertion_results, {:array, :map}, default: []
    field :checked_at, :utc_datetime

    # Phase 0 additions
    field :health_verdict, Ecto.Enum, values: [:healthy, :degraded, :failed, :unknown]
    field :check_mode, :string
    field :operation, :string
    field :execution_status, :string

    # Execution dimensions
    field :browser_profile_id, :binary_id
    field :session_profile_id, :binary_id
    field :scenario_id, :binary_id
    field :location_id, :binary_id
    field :worker_id, :string
    field :backend_identity, :string
    field :identity_id, :binary_id
    field :attempt_number, :integer, default: 1

    # Idempotency — same execution_cycle_id means same result
    field :execution_cycle_id, :string
    field :invocation_id, :binary_id

    # Populated for inspect_certificate results
    field :ssl_expiry_date, :utc_datetime

    # Timing breakdown
    field :scheduled_at, :utc_datetime
    field :started_at, :utc_datetime
    field :completed_at, :utc_datetime

    # Config and assertions as actually executed
    field :effective_config, :map, default: %{}

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(result, attrs) do
    result
    |> cast(attrs, [
      :page_id, :instance_id, :monitor_id, :run_id, :profile_name, :url,
      :status, :response_time_ms, :error,
      :accessibility_violations_count, :broken_links_count,
      :console_errors_present, :screenshot_s3_key, :partial,
      :assertion_results, :checked_at,
      :health_verdict, :check_mode, :operation, :execution_status,
      :browser_profile_id, :session_profile_id, :scenario_id,
      :location_id, :worker_id, :backend_identity, :identity_id,
      :attempt_number, :execution_cycle_id, :invocation_id,
      :scheduled_at, :started_at, :completed_at, :effective_config,
      :ssl_expiry_date
    ])
    |> validate_required([:instance_id, :checked_at])
  end
end
