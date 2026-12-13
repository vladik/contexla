defmodule Contexla.Applications.ContentFeeder.Repo.Migrations.RenameSourcesToFeeds do
  use Ecto.Migration

  def change do
    rename table(:sources, prefix: "content_feeder"), to: table(:feeds, prefix: "content_feeder")
    rename table(:entries, prefix: "content_feeder"), :source_id, to: :feed_id
    rename table(:runs, prefix: "content_feeder"), :source_id, to: :feed_id
  end
end
