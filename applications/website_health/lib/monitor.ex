defmodule Contexla.Applications.WebsiteHealth.Monitor do
  use Ecto.Schema
  import Ecto.Changeset

  @schema_prefix "contexla_website_health"
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "monitors" do
    field(:instance_id, :binary_id)
    field(:name, :string)
    field(:base_url, :string)
    field(:connection_id, :string)

    field(:health_state, Ecto.Enum, values: [:healthy, :degraded, :failed, :unknown])

    field(:operational_state, Ecto.Enum,
      values: [:active, :paused, :maintenance],
      default: :active
    )

    field(:browser_profile_ids, {:array, :binary_id}, default: [])
    field(:identity_id, :binary_id)
    field(:session_profile_id, :binary_id)
    field(:routing_profile_id, :binary_id)

    field(:screenshot_storage_connection_id, :string)

    field(:global_checks, {:array, :map}, default: [])

    field(:health_policy, :map, default: %{})
    field(:execution_config, :map, default: %{})
    field(:notification_policy, :map, default: %{})
    field(:location_policy, :map, default: %{})
    field(:retry_policy, :map, default: %{})

    field(:last_checked_at, :utc_datetime)
    field(:last_healthy_at, :utc_datetime)
    field(:last_failed_at, :utc_datetime)

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(monitor, attrs) do
    monitor
    |> cast(attrs, [
      :instance_id,
      :name,
      :base_url,
      :connection_id,
      :screenshot_storage_connection_id,
      :health_state,
      :operational_state,
      :browser_profile_ids,
      :identity_id,
      :session_profile_id,
      :routing_profile_id,
      :global_checks,
      :health_policy,
      :execution_config,
      :notification_policy,
      :location_policy,
      :retry_policy,
      :last_checked_at,
      :last_healthy_at,
      :last_failed_at
    ])
    |> validate_required([:instance_id, :name])
    |> validate_length(:name, min: 1, max: 200)
  end
end
