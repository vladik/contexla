defmodule Contexla.Platform.Repo.Migrations.CreateUserPreferences do
  use Ecto.Migration

  def change do
    create table(:user_preferences, primary_key: false) do
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :key, :text, null: false
      add :value, :map, null: false, default: %{}
      add :updated_at, :utc_datetime, null: false
    end

    create unique_index(:user_preferences, [:user_id, :key])
  end
end
