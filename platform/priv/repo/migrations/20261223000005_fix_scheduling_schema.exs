defmodule Contexla.Platform.Repo.Migrations.FixSchedulingSchema do
  use Ecto.Migration

  def change do
    rename table(:scheduled_maintenance), to: table(:scheduling_maintenance_windows)

    alter table(:scheduled_operations) do
      add :notification_group_id, :binary_id
      add :max_concurrent, :integer
      add :triggers_operation_id, :string
      add :triggers_input_mapping, :map
      remove :last_run_at, :utc_datetime
    end
  end
end
