defmodule Contexla.Platform.Repo.Migrations.AddExecutionNoteToApprovalRequests do
  use Ecto.Migration

  def change do
    alter table(:intelligence_approval_requests) do
      add :execution_note, :text
    end
  end
end
