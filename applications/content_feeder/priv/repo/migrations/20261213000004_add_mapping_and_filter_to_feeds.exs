defmodule Contexla.Applications.ContentFeeder.Repo.Migrations.AddMappingAndFilterToFeeds do
  use Ecto.Migration

  def change do
    alter table(:feeds, prefix: "content_feeder") do
      add :field_mappings, {:array, :map}, null: false, default: []
      add :filter_rules, {:array, :map}, null: false, default: []
    end
  end
end
