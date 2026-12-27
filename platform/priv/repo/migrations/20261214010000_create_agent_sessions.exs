defmodule Contexla.Platform.Repo.Migrations.CreateAgentSessions do
  use Ecto.Migration

  def change do
    create table(:agent_sessions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false

      add :application_instance_id,
          references(:application_instances, type: :binary_id, on_delete: :nilify_all)

      add :provider_key, :string, null: false
      add :model, :string, null: false
      add :title, :string
      add :status, :string, null: false, default: "active"
      timestamps(type: :utc_datetime)
    end

    create index(:agent_sessions, [:user_id, :updated_at])
    create index(:agent_sessions, [:application_instance_id])

    create table(:agent_turns, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :agent_session_id,
          references(:agent_sessions, type: :binary_id, on_delete: :delete_all),
          null: false

      add :role, :string, null: false
      add :content, :text, null: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:agent_turns, [:agent_session_id, :inserted_at])
  end
end
