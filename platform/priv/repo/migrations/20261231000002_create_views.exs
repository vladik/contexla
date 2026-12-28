defmodule Contexla.Platform.Repo.Migrations.CreateViews do
  use Ecto.Migration

  def change do
    create table(:views, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :application_instance_id,
          references(:application_instances, type: :binary_id, on_delete: :restrict),
          null: false

      add :view_definition_id, :string, null: false
      add :name, :string, null: false
      add :slug, :string, null: false
      add :config, :map, null: false, default: %{}
      add :access_mode, :string, null: false, default: "authenticated"
      add :published_at, :utc_datetime, null: true

      timestamps(type: :utc_datetime)
    end

    create unique_index(:views, [:slug])
    create index(:views, [:application_instance_id])
  end
end
