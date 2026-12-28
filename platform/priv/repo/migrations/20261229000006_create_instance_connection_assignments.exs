defmodule Contexla.Platform.Repo.Migrations.CreateInstanceConnectionAssignments do
  use Ecto.Migration

  def change do
    create table(:instance_connection_assignments, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :instance_id,
          references(:application_instances, type: :binary_id, on_delete: :delete_all),
          null: false

      add :connection_id,
          references(:connections, type: :binary_id, on_delete: :delete_all),
          null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:instance_connection_assignments, [:instance_id, :connection_id])
    create index(:instance_connection_assignments, [:connection_id])
  end
end
