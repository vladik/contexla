defmodule Contexla.Platform.Repo.Migrations.AddUserBookmarks do
  use Ecto.Migration

  def change do
    create table(:user_bookmarks, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :url, :text, null: false
      add :name, :text, null: false
      add :position, :integer, null: false, default: 0

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:user_bookmarks, [:user_id])
    create unique_index(:user_bookmarks, [:user_id, :url])
  end
end
