defmodule Contexla.Platform.Repo.Migrations.RebuildToolInvocations do
  use Ecto.Migration

  def up do
    # Drop the legacy schema (from the old capability-runtime era).
    # No live code maps to it; the Tools SDK now works via registered packages,
    # not DB-persisted tool records.
    drop_if_exists table(:tool_invocations)
    drop_if_exists table(:tools)

    create table(:tool_invocations, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :tool_id, :string, null: false
      add :tool_version, :string, null: false
      add :actor_user_id, references(:users, type: :binary_id, on_delete: :nilify_all)

      add :application_instance_id,
          references(:application_instances, type: :binary_id, on_delete: :delete_all),
          null: false

      add :input, :map, null: false, default: %{}
      add :output, :map
      add :status, :string, null: false, default: "pending"
      add :error, :map
      add :started_at, :utc_datetime
      add :completed_at, :utc_datetime

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:tool_invocations, [:application_instance_id, :inserted_at])
    create index(:tool_invocations, [:tool_id, :status])
  end

  def down do
    drop table(:tool_invocations)
  end
end
