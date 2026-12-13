defmodule Contexla.Platform.Repo.Migrations.CreateScheduledMaintenance do
  use Ecto.Migration

  def change do
    create table(:scheduled_maintenance, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :application_instance_id, :binary_id, null: false
      add :resource_id, :string, null: false
      add :label, :string
      add :cron_expression, :string, null: false
      add :duration_seconds, :integer, null: false
      add :enabled, :boolean, null: false, default: true

      timestamps(type: :utc_datetime)
    end

    create index(:scheduled_maintenance, [:application_instance_id])
    create index(:scheduled_maintenance, [:application_instance_id, :resource_id])
  end
end
