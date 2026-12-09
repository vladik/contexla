defmodule Contexla.Platform.Repo.Migrations.AddActivityIndexes do
  use Ecto.Migration

  def change do
    create index(:operation_runs, [:started_at, :id])
    create index(:operation_runs, [:status, :started_at])
  end
end
