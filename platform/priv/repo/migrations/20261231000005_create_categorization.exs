defmodule Contexla.Platform.Repo.Migrations.CreateCategorization do
  use Ecto.Migration

  def change do
    create table(:tags, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :name, :text, null: false
      add :normalized_name, :text, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:tags, [:normalized_name])

    create table(:resource_tags, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :tag_id, references(:tags, type: :binary_id, on_delete: :restrict), null: false
      add :resource_type, :text, null: false
      add :resource_id, :text, null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:resource_tags, [:resource_type, :resource_id, :tag_id])
    create index(:resource_tags, [:tag_id, :resource_type, :resource_id])

    create constraint(:resource_tags, :resource_type_allowlist,
             check: "resource_type = 'application_instance'"
           )
  end
end
