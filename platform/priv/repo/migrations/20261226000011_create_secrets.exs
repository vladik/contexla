defmodule Contexla.Platform.Repo.Migrations.CreateSecrets do
  use Ecto.Migration

  def change do
    create table(:secrets, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :name, :text, null: false
      add :description, :text
      add :encrypted_value, :text, null: false
      add :version, :integer, null: false, default: 1
      add :expires_at, :utc_datetime
      add :disabled_at, :utc_datetime
      add :created_by_user_id, :binary_id

      timestamps(type: :utc_datetime)
    end

    create unique_index(:secrets, [:name])
    create index(:secrets, [:created_by_user_id])
  end
end
