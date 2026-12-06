defmodule Contexla.Applications.UptimeMonitor.Repo.Migrations.CreateUptimeTables do
  use Ecto.Migration

  def change do
    execute("CREATE SCHEMA IF NOT EXISTS contexla_uptime", "DROP SCHEMA IF EXISTS contexla_uptime CASCADE")

    create table(:targets, primary_key: false, prefix: "contexla_uptime") do
      add :id, :binary_id, primary_key: true
      add :application_instance_id, :binary_id, null: false
      add :name, :string, null: false
      add :connection_id, :string, null: false
      add :path, :string, null: false
      add :enabled, :boolean, default: true, null: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:targets, [:application_instance_id], prefix: "contexla_uptime")

    create table(:check_results, primary_key: false, prefix: "contexla_uptime") do
      add :id, :binary_id, primary_key: true
      add :target_id, :binary_id, null: false
      add :application_instance_id, :binary_id, null: false
      add :status, :string, null: false, default: "down"
      add :response_time_ms, :integer
      add :error, :string
      add :checked_at, :utc_datetime, null: false
    end

    create index(:check_results, [:target_id, :checked_at], prefix: "contexla_uptime")
    create index(:check_results, [:application_instance_id], prefix: "contexla_uptime")
  end
end
