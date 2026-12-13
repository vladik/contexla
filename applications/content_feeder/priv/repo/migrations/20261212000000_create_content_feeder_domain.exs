defmodule Contexla.Applications.ContentFeeder.Repo.Migrations.CreateContentFeederDomain do
  use Ecto.Migration

  def change do
    create table(:sources, primary_key: false, prefix: "content_feeder") do
      add :id, :binary_id, primary_key: true
      add :application_instance_id, :binary_id, null: false
      add :name, :string, null: false
      add :url, :string, null: false
      add :source_type, :string, null: false, default: "rss"
      add :status, :string, null: false, default: "active"
      add :source_connection_id, :binary_id
      add :destination_connection_id, :binary_id
      add :cron_expression, :string
      add :entry_count, :integer, null: false, default: 0
      add :last_fetched_at, :utc_datetime
      add :settings, :map, null: false, default: %{}
      timestamps(type: :utc_datetime)
    end

    create unique_index(:sources, [:application_instance_id, :name], prefix: "content_feeder")
    create index(:sources, [:application_instance_id], prefix: "content_feeder")

    create table(:entries, primary_key: false, prefix: "content_feeder") do
      add :id, :binary_id, primary_key: true
      add :source_id, references(:sources, type: :binary_id, on_delete: :delete_all), null: false
      add :identity_key, :string, null: false
      add :title, :string
      add :url, :string
      add :author, :string
      add :summary, :text
      add :published_at, :utc_datetime
      add :raw, :map, null: false, default: %{}
      add :status, :string, null: false, default: "pending"
      add :fetched_at, :utc_datetime, null: false
      add :delivered_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create unique_index(:entries, [:source_id, :identity_key], prefix: "content_feeder")
    create index(:entries, [:source_id, :status], prefix: "content_feeder")
    create index(:entries, [:source_id, :fetched_at], prefix: "content_feeder")

    create table(:runs, primary_key: false, prefix: "content_feeder") do
      add :id, :binary_id, primary_key: true
      add :source_id, references(:sources, type: :binary_id, on_delete: :delete_all), null: false
      add :application_instance_id, :binary_id, null: false
      add :initiated_by_user_id, :binary_id
      add :status, :string, null: false, default: "running"
      add :entries_fetched, :integer, null: false, default: 0
      add :entries_new, :integer, null: false, default: 0
      add :entries_skipped, :integer, null: false, default: 0
      add :error, :map
      add :started_at, :utc_datetime
      add :completed_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create index(:runs, [:source_id], prefix: "content_feeder")
    create index(:runs, [:application_instance_id], prefix: "content_feeder")
  end
end
