defmodule Contexla.Applications.WebsiteHealth.HealthSlot do
  use Ecto.Schema
  import Ecto.Changeset

  @schema_prefix "contexla_website_health"
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  # One slot per execution dimension: Page × Operation × Browser Profile ×
  # Session Profile × Scenario × Access Profile × Location × Backend Identity.
  #
  # Monitor-level checks (cert, DNS): page_id = nil, backend_identity = "hostname:port"
  # Cert slot example: (monitor_id, nil, "cert_check", nil, nil, nil, nil, nil, "example.com:443")
  #
  # Deactivation: when a profile/location is removed, slots deactivate.
  # Open HealthIssues from deactivated slots close as "configuration_removed",
  # not as recovered — the UI distinguishes the two.

  schema "health_slots" do
    field(:monitor_id, :binary_id)
    field(:page_id, :binary_id)
    field(:instance_id, :binary_id)

    field(:operation, :string)

    field(:browser_profile_id, :binary_id)
    field(:session_profile_id, :binary_id)
    field(:scenario_id, :binary_id)
    field(:identity_id, :binary_id)
    field(:location_id, :string)
    field(:backend_identity, :string)

    field(:health_state, Ecto.Enum,
      values: [:healthy, :degraded, :failed, :unknown],
      default: :unknown
    )

    # Preserved through unknown transitions.
    # Unknown freshness does not erase last known failure state.
    field(:last_confirmed_verdict, Ecto.Enum, values: [:healthy, :degraded, :failed])

    field(:consecutive_failures, :integer, default: 0)
    field(:consecutive_successes, :integer, default: 0)

    field(:last_check_result_id, :binary_id)
    field(:execution_cycle_id, :string)

    field(:last_checked_at, :utc_datetime)
    field(:last_healthy_at, :utc_datetime)
    field(:last_failed_at, :utc_datetime)
    # Becomes unknown when now() > stale_after (missed schedule detection)
    field(:stale_after, :utc_datetime)

    field(:active, :boolean, default: true)
    field(:deactivated_at, :utc_datetime)
    field(:deactivation_reason, :string)

    timestamps(type: :utc_datetime)
  end

  def changeset(slot, attrs) do
    slot
    |> cast(attrs, [
      :monitor_id,
      :page_id,
      :instance_id,
      :operation,
      :browser_profile_id,
      :session_profile_id,
      :scenario_id,
      :identity_id,
      :location_id,
      :backend_identity,
      :health_state,
      :last_confirmed_verdict,
      :consecutive_failures,
      :consecutive_successes,
      :last_check_result_id,
      :execution_cycle_id,
      :last_checked_at,
      :last_healthy_at,
      :last_failed_at,
      :stale_after,
      :active,
      :deactivated_at,
      :deactivation_reason
    ])
    |> validate_required([:monitor_id, :instance_id, :operation])
  end

  def deactivate_changeset(slot, reason) do
    change(slot,
      active: false,
      deactivated_at: DateTime.utc_now(:second),
      deactivation_reason: reason
    )
  end
end
