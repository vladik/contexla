defmodule Contexla.Applications.WebsiteHealth.CheckResult do
  use Ecto.Schema
  import Ecto.Changeset

  @schema_prefix "contexla_website_health"
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "check_results" do
    field(:page_id, :binary_id)
    field(:instance_id, :binary_id)
    field(:monitor_id, :binary_id)
    field(:run_id, :binary_id)
    field(:health_slot_id, :binary_id)

    field(:health_verdict, Ecto.Enum, values: [:healthy, :degraded, :failed, :unknown])
    field(:check_mode, :string)
    field(:operation, :string)
    field(:execution_status, :string)

    field(:checked_at, :utc_datetime)
    field(:response_time_ms, :integer)
    field(:ssl_expiry_date, :utc_datetime)

    field(:browser_profile_id, :binary_id)
    field(:session_profile_id, :binary_id)
    field(:scenario_id, :binary_id)
    field(:location_id, :string)
    field(:actual_location, :string)
    field(:worker_id, :string)
    field(:backend_identity, :string)
    field(:identity_id, :binary_id)
    field(:attempt_number, :integer, default: 1)
    field(:invocation_id, :binary_id)
    field(:execution_cycle_id, :string)

    field(:scheduled_at, :utc_datetime)
    field(:started_at, :utc_datetime)
    field(:completed_at, :utc_datetime)

    field(:effective_config, :map, default: %{})
    field(:evidence, :map, default: %{})

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(result, attrs) do
    result
    |> cast(attrs, [
      :page_id,
      :instance_id,
      :monitor_id,
      :run_id,
      :health_slot_id,
      :health_verdict,
      :check_mode,
      :operation,
      :execution_status,
      :checked_at,
      :response_time_ms,
      :ssl_expiry_date,
      :browser_profile_id,
      :session_profile_id,
      :scenario_id,
      :location_id,
      :actual_location,
      :worker_id,
      :backend_identity,
      :identity_id,
      :attempt_number,
      :invocation_id,
      :execution_cycle_id,
      :scheduled_at,
      :started_at,
      :completed_at,
      :effective_config,
      :evidence
    ])
    |> validate_required([:instance_id, :checked_at])
  end
end
