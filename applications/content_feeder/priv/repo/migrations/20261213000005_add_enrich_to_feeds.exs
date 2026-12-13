defmodule Contexla.Applications.ContentFeeder.Repo.Migrations.AddEnrichToFeeds do
  use Ecto.Migration

  def change do
    alter table(:feeds, prefix: "content_feeder") do
      add :enrich_content, :boolean, null: false, default: false
    end
  end
end
