defmodule Contexla.Applications.WebsiteHealth.Monitor do
  use Ecto.Schema
  import Ecto.Changeset

  @schema_prefix "contexla_website_health"
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "monitors" do
    field :instance_id, :binary_id
    field :name, :string
    field :base_url, :string

    # Aggregate health derived from health_slots
    field :health_state, Ecto.Enum, values: [:healthy, :degraded, :failed, :unknown]
    field :operational_state, Ecto.Enum,
      values: [:active, :paused, :maintenance], default: :active

    # Legacy flat fields — kept for existing workers during Phase 0.
    # Replaced by browser_profile_ids + global_checks in Phase 1.
    field :connection_id, :string
    field :view_profiles, {:array, :string}, default: ["desktop"]
    field :collect, {:array, :string}, default: ["screenshot", "inspect_links", "console_errors"]
    field :global_rules, {:array, :map}, default: []
    field :screenshot_storage_connection_id, :string
    field :screenshot_storage_when, :string, default: "always"
    field :location, :string
    field :notification_group_id, :string
    field :view_profile_configs, :map, default: %{}

    # Phase 0 additions: profile references
    field :browser_profile_ids, {:array, :binary_id}, default: []
    field :identity_id, :binary_id
    field :routing_profile_id, :binary_id

    # Typed check definitions (supplement / replace global_rules)
    field :global_checks, {:array, :map}, default: []

    # JSONB policy documents — see v5 plan for field definitions
    field :health_policy, :map, default: %{}
    field :execution_config, :map, default: %{}
    field :notification_policy, :map, default: %{}
    field :location_policy, :map, default: %{}
    field :retry_policy, :map, default: %{}

    field :last_checked_at, :utc_datetime
    field :last_healthy_at, :utc_datetime
    field :last_failed_at, :utc_datetime

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(monitor, attrs) do
    monitor
    |> cast(attrs, [
      :instance_id, :name, :base_url, :connection_id,
      :health_state, :operational_state,
      :view_profiles, :collect, :global_rules,
      :screenshot_storage_connection_id, :screenshot_storage_when,
      :location, :notification_group_id, :view_profile_configs,
      :browser_profile_ids, :identity_id, :routing_profile_id,
      :global_checks,
      :health_policy, :execution_config, :notification_policy,
      :location_policy, :retry_policy,
      :last_checked_at, :last_healthy_at, :last_failed_at
    ])
    |> validate_required([:instance_id, :name])
    |> validate_length(:name, min: 1, max: 200)
  end
end
