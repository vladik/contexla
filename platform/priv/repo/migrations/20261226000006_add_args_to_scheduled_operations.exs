defmodule Contexla.Platform.Repo.Migrations.AddArgsToScheduledOperations do
  use Ecto.Migration

  def change do
    alter table(:scheduled_operations) do
      add :args, :map
    end
  end
end
