defmodule Contexla.Applications.ContentFeeder.Repo.Migrations.AddSourceConfig do
  use Ecto.Migration

  def change do
    alter table(:sources, prefix: "content_feeder") do
      add :notification_group_id, :binary_id
      add :destination_path, :string
      add :require_approval, :boolean, null: false, default: false
    end
  end
end
