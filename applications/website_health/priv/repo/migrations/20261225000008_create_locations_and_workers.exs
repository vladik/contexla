defmodule Contexla.Applications.WebsiteHealth.Repo.Migrations.CreateLocationsAndWorkers do
  use Ecto.Migration

  def change do
    create table(:locations, prefix: "contexla_website_health", primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :name, :string, null: false
      add :region_code, :string
      add :display_name, :string
      add :capabilities, :map, default: %{}
      add :enabled, :boolean, default: true, null: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:locations, [:region_code], prefix: "contexla_website_health")

    create table(:workers, prefix: "contexla_website_health", primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :name, :string, null: false
      add :location_id,
          references(:locations,
            type: :binary_id,
            prefix: "contexla_website_health",
            on_delete: :nilify_all
          )
      add :capabilities, :map, default: %{}
      add :status, :string, null: false, default: "available"
      add :last_seen_at, :utc_datetime
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:workers, [:location_id], prefix: "contexla_website_health")
    create index(:workers, [:status], prefix: "contexla_website_health")
  end
end
