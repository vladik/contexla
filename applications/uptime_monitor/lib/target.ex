defmodule Contexla.Applications.UptimeMonitor.Target do
  use Ecto.Schema
  import Ecto.Changeset

  @schema_prefix "contexla_uptime"
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "targets" do
    field(:application_instance_id, :binary_id)
    field(:name, :string)
    field(:connection_id, :string)
    field(:path, :string)
    field(:enabled, :boolean, default: true)
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(target, attrs) do
    target
    |> cast(attrs, [:application_instance_id, :name, :connection_id, :path, :enabled])
    |> validate_required([:application_instance_id, :name, :connection_id, :path])
    |> validate_length(:name, min: 1, max: 200)
    |> validate_length(:path, min: 1, max: 1000)
  end
end
