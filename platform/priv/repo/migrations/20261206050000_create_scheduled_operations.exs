defmodule Contexla.Platform.Repo.Migrations.CreateScheduledOperations do
  use Ecto.Migration

  def change do
    create table(:scheduled_operations, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :application_instance_id,
          references(:application_instances, type: :binary_id, on_delete: :delete_all),
          null: false

      add :operation_id, :string, null: false
      add :cron_expression, :string, null: false
      add :enabled, :boolean, default: true, null: false
      add :last_run_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create index(:scheduled_operations, [:application_instance_id])
    create index(:scheduled_operations, [:enabled])
  end
end
