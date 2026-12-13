defmodule Contexla.Platform.ScheduledOperations.ScheduledOperation do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "scheduled_operations" do
    field :application_instance_id, :binary_id
    field :operation_id, :string
    field :cron_expression, :string
    field :enabled, :boolean, default: true
    field :last_run_at, :utc_datetime
    field :notification_group_id, :binary_id
    field :max_attempts, :integer, default: 3
    field :max_concurrent, :integer
    field :resource_id, :string
    field :triggers_operation_id, :string
    field :triggers_input_mapping, :map

    timestamps(type: :utc_datetime)
  end

  def changeset(sched, attrs) do
    sched
    |> cast(attrs, [:application_instance_id, :operation_id, :cron_expression, :enabled, :last_run_at, :notification_group_id, :max_attempts, :max_concurrent, :resource_id, :triggers_operation_id, :triggers_input_mapping])
    |> validate_required([:application_instance_id, :operation_id, :cron_expression])
    |> validate_cron_expression()
  end

  defp validate_cron_expression(changeset) do
    validate_change(changeset, :cron_expression, fn _, expr ->
      case String.split(String.trim(expr)) do
        [_, _, _, _, _] -> []
        _ -> [cron_expression: "must have exactly 5 fields (minute hour day month weekday)"]
      end
    end)
  end
end
