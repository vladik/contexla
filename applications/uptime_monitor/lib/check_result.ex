defmodule Contexla.Applications.UptimeMonitor.CheckResult do
  use Ecto.Schema
  import Ecto.Changeset

  @schema_prefix "contexla_uptime"
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "check_results" do
    field(:target_id, :binary_id)
    field(:application_instance_id, :binary_id)
    field(:status, Ecto.Enum, values: [:up, :down], default: :down)
    field(:response_time_ms, :integer)
    field(:error, :string)
    field(:checked_at, :utc_datetime)
  end

  def changeset(result, attrs) do
    result
    |> cast(attrs, [
      :target_id,
      :application_instance_id,
      :status,
      :response_time_ms,
      :error,
      :checked_at
    ])
    |> validate_required([:target_id, :application_instance_id, :status, :checked_at])
  end
end
