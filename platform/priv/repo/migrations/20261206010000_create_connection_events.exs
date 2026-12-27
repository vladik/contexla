defmodule Contexla.Platform.Repo.Migrations.CreateConnectionEvents do
  use Ecto.Migration

  def change do
    create table(:connection_events, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :connection_id, references(:connections, type: :binary_id, on_delete: :delete_all),
        null: false

      add :connector_key, :string, null: false
      add :event_type, :string, null: false
      add :outcome, :string
      add :error_code, :string
      add :duration_ms, :integer
      add :metadata, :map, null: false, default: %{}
      add :inserted_at, :utc_datetime, null: false
    end

    create index(:connection_events, [:connection_id, :inserted_at])
    create index(:connection_events, [:connector_key, :inserted_at])
  end
end
