defmodule Contexla.Platform.Repo.Migrations.AddExecutionFieldsToToolInvocations do
  use Ecto.Migration

  def change do
    alter table(:tool_invocations) do
      add :execution_status, :string
      add :queue_timeout_seconds, :integer
      add :worker_node, :string
      add :location_tag, :string
    end

    # Partial index for the QueueTimeoutSweeper — only scans pending rows that
    # have a timeout configured, keeping the sweep query fast even on large tables.
    create index(:tool_invocations, [:inserted_at],
             where: "status = 'pending' AND queue_timeout_seconds IS NOT NULL",
             name: :tool_invocations_pending_timeout_idx
           )
  end
end
