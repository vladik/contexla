defmodule Contexla.Applications.WebsiteHealth.ScheduledOperation do
  use Ecto.Schema
  import Ecto.Changeset

  @schema_prefix "contexla_website_health"
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @valid_operations [
    "http_check",
    "inspect_certificate",
    "resolve_dns",
    "check_domain_expiry",
    "crawl"
  ]
  @valid_overlap_policies ["skip", "queue", "allow"]

  schema "scheduled_operations" do
    field(:monitor_id, :binary_id)
    field(:instance_id, :binary_id)
    field(:operation_type, :string)
    field(:cron_expression, :string)
    field(:overlap_policy, :string, default: "skip")
    field(:queue_timeout_seconds, :integer, default: 300)
    field(:enabled, :boolean, default: true)
    field(:paused, :boolean, default: false)
    field(:last_triggered_at, :utc_datetime)
    field(:next_scheduled_at, :utc_datetime)

    timestamps(type: :utc_datetime)
  end

  def changeset(op, attrs) do
    op
    |> cast(attrs, [
      :monitor_id,
      :instance_id,
      :operation_type,
      :cron_expression,
      :overlap_policy,
      :queue_timeout_seconds,
      :enabled,
      :paused,
      :last_triggered_at,
      :next_scheduled_at
    ])
    |> validate_required([:monitor_id, :instance_id, :operation_type])
    |> validate_inclusion(:operation_type, @valid_operations)
    |> validate_inclusion(:overlap_policy, @valid_overlap_policies)
    |> unique_constraint([:monitor_id, :operation_type])
  end
end
