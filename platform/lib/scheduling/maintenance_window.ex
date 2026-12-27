defmodule Contexla.Platform.Scheduling.MaintenanceWindow do
  use Ecto.Schema
  import Ecto.Changeset

  alias Contexla.Platform.Scheduling.Cron

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "scheduling_maintenance_windows" do
    field :application_instance_id, :binary_id
    field :resource_id, :string
    field :label, :string
    field :cron_expression, :string
    field :duration_seconds, :integer
    field :enabled, :boolean, default: true

    timestamps(type: :utc_datetime)
  end

  def changeset(window, attrs) do
    window
    |> cast(attrs, [
      :application_instance_id,
      :resource_id,
      :label,
      :cron_expression,
      :duration_seconds,
      :enabled
    ])
    |> validate_required([
      :application_instance_id,
      :resource_id,
      :cron_expression,
      :duration_seconds
    ])
    |> validate_number(:duration_seconds, greater_than: 0)
    |> validate_cron_expression()
  end

  defp validate_cron_expression(changeset) do
    validate_change(changeset, :cron_expression, fn _, expr ->
      case Cron.parse(expr) do
        {:ok, _} -> []
        {:error, msg} -> [cron_expression: "invalid cron expression: #{msg}"]
      end
    end)
  end
end
