defmodule Contexla.Platform.Repo.Migrations.CreateAgentApprovalRequests do
  use Ecto.Migration

  def change do
    create table(:agent_approval_requests, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :requested_by_user_id,
          references(:users, type: :binary_id, on_delete: :delete_all),
          null: false

      add :agent_session_id,
          references(:agent_sessions, type: :binary_id, on_delete: :nilify_all)

      add :instance_id, :binary_id, null: false
      add :operation_id, :string, null: false
      add :input, :map, null: false, default: %{}
      add :status, :string, null: false, default: "pending"

      add :resolved_by_user_id,
          references(:users, type: :binary_id, on_delete: :nilify_all)

      add :resolved_at, :utc_datetime
      add :run_id, :binary_id
      timestamps(type: :utc_datetime)
    end

    create index(:agent_approval_requests, [:status, :inserted_at])
    create index(:agent_approval_requests, [:requested_by_user_id])
    create index(:agent_approval_requests, [:agent_session_id])
  end
end
