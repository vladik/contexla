defmodule Contexla.Platform.Repo.Migrations.AddTriggerChain do
  use Ecto.Migration

  def change do
    alter table(:scheduled_operations) do
      add :triggers_operation_id, :string, null: true
      add :triggers_input_mapping, :map, null: true
    end

    alter table(:operation_runs) do
      add :triggers_operation_id, :string, null: true
      add :triggers_input_mapping, :map, null: true
    end
  end
end
