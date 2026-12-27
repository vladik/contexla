defmodule Contexla.Platform.Repo.Migrations.CreateBackgroundWorkflowRuns do
  use Ecto.Migration

  def change do
    create table(:background_workflow_runs, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :type, :string, null: false
      add :status, :string, null: false, default: "running"
      add :jobs_total, :integer
      add :jobs_completed, :integer, null: false, default: 0

      add :application_instance_id,
          references(:application_instances, type: :binary_id, on_delete: :nilify_all)

      add :metadata, :map, default: %{}
      add :error, :text
      add :started_at, :utc_datetime, null: false
      add :completed_at, :utc_datetime

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:background_workflow_runs, [:application_instance_id])
    create index(:background_workflow_runs, [:type, :status])
    create index(:background_workflow_runs, [:inserted_at])
  end
end
