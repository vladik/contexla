defmodule Contexla.Platform.Repo.Migrations.AddDurableTurnState do
  use Ecto.Migration

  def change do
    # Persisted turn status for page-refresh and cross-browser protection.
    # Existing turns are all completed; new turns can be pending or interrupted.
    alter table(:intelligence_turns) do
      add :status, :string, null: false, default: "completed"
      add :updated_at, :utc_datetime
    end

    # Backfill updated_at for existing rows so we can make it not null.
    execute(
      "UPDATE intelligence_turns SET updated_at = inserted_at WHERE updated_at IS NULL",
      "SELECT 1"
    )

    alter table(:intelligence_turns) do
      modify :updated_at, :utc_datetime, null: false
    end

    # Approval correlation: link each request to the agent turn that triggered it.
    alter table(:intelligence_approval_requests) do
      add :turn_id,
          references(:intelligence_turns, type: :binary_id, on_delete: :nilify_all)
    end

    create index(:intelligence_approval_requests, [:turn_id])
  end
end
