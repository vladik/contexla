defmodule Contexla.Applications.ContentFeeder.Repo.Migrations.WidenEntryTextColumns do
  use Ecto.Migration

  # RSS feed URLs and identity keys can exceed varchar(255) — BBC iPlayer tracking
  # URLs routinely reach 400+ characters. Widen to text (unlimited in Postgres).
  def change do
    alter table(:entries, prefix: "content_feeder") do
      modify :identity_key, :text
      modify :url, :text
      modify :title, :text
      modify :author, :text
      modify :summary, :text
    end
  end
end
