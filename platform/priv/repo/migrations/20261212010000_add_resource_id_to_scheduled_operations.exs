defmodule Contexla.Platform.Repo.Migrations.AddResourceIdToScheduledOperations do
  use Ecto.Migration

  def change do
    alter table(:scheduled_operations) do
      add :resource_id, :string
    end

    create index(:scheduled_operations, [:application_instance_id, :resource_id])
  end
end
