defmodule Contexla.Platform.Repo.Migrations.CreateArtifacts do
  use Ecto.Migration

  def change do
    create table(:artifacts, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :resource_type, :string, null: false
      add :resource_id, :string, null: false

      add :application_instance_id,
          references(:application_instances, type: :binary_id, on_delete: :nothing),
          null: true

      add :object_key, :string, null: false
      add :filename, :string, null: false
      add :content_type, :string, null: false
      add :size_bytes, :bigint, null: false
      add :sha256, :string, null: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:artifacts, [:object_key])
    create index(:artifacts, [:resource_type, :resource_id])
    create index(:artifacts, [:application_instance_id])
  end
end
