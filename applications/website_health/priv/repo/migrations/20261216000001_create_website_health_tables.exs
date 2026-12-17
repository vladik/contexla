defmodule Contexla.Applications.WebsiteHealth.Repo.Migrations.CreateWebsiteHealthTables do
  use Ecto.Migration

  def up do
    execute "CREATE SCHEMA IF NOT EXISTS contexla_website_health"

    create table(:pages, primary_key: false, prefix: "contexla_website_health") do
      add :id, :binary_id, primary_key: true, default: fragment("gen_random_uuid()")
      add :instance_id, :binary_id, null: false
      add :name, :text, null: false
      add :connection_id, :text, null: false
      add :path, :text, null: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:pages, [:instance_id], prefix: "contexla_website_health")

    create table(:check_results, primary_key: false, prefix: "contexla_website_health") do
      add :id, :binary_id, primary_key: true, default: fragment("gen_random_uuid()")
      add :page_id, references(:pages, type: :binary_id, on_delete: :delete_all), null: false
      add :instance_id, :binary_id, null: false
      add :status, :text, null: false
      add :response_time_ms, :integer
      add :error, :text
      add :checked_at, :utc_datetime, null: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:check_results, [:instance_id, :checked_at], prefix: "contexla_website_health")
    create index(:check_results, [:page_id, :checked_at], prefix: "contexla_website_health")
  end

  def down do
    drop table(:check_results, prefix: "contexla_website_health")
    drop table(:pages, prefix: "contexla_website_health")
    execute "DROP SCHEMA IF EXISTS contexla_website_health CASCADE"
  end
end
