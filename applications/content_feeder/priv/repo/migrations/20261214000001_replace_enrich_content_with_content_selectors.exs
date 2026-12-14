defmodule Contexla.Applications.ContentFeeder.Repo.Migrations.ReplaceEnrichContentWithContentSelectors do
  use Ecto.Migration

  def change do
    alter table(:feeds, prefix: "content_feeder") do
      remove :enrich_content, :boolean, default: false
      add :content_selectors, :map, default: %{}
    end
  end
end
