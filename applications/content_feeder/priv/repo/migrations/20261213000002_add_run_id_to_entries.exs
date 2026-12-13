defmodule Contexla.Applications.ContentFeeder.Repo.Migrations.AddRunIdToEntries do
  use Ecto.Migration

  def change do
    alter table(:entries, prefix: "content_feeder") do
      add :run_id, references(:runs, type: :binary_id, on_delete: :nilify_all)
    end

    create index(:entries, [:run_id, :status], prefix: "content_feeder")
  end
end
