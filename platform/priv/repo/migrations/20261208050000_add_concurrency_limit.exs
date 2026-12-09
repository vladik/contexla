defmodule Contexla.Platform.Repo.Migrations.AddConcurrencyLimit do
  use Ecto.Migration

  def change do
    alter table(:scheduled_operations) do
      add :max_concurrent, :integer, null: true
    end

    create index(:operation_runs, [:application_instance_id, :operation_id, :status])
  end
end
