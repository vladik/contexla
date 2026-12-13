defmodule Contexla.Applications.ContentFeeder.FeedItem do
  @moduledoc "One content item ingested from a Feed. Identity key prevents duplicates."

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  @schema_prefix "content_feeder"

  @statuses ~w(pending delivered skipped failed)a

  schema "feed_items" do
    field :identity_key, :string
    field :title, :string
    field :url, :string
    field :author, :string
    field :summary, :string
    field :published_at, :utc_datetime
    field :raw, :map, default: %{}
    field :status, Ecto.Enum, values: @statuses, default: :pending
    field :fetched_at, :utc_datetime
    field :delivered_at, :utc_datetime
    belongs_to :feed, Contexla.Applications.ContentFeeder.Feed
    timestamps(type: :utc_datetime)
  end

  def create_changeset(item, attrs) do
    item
    |> cast(attrs, [
      :feed_id,
      :identity_key,
      :title,
      :url,
      :author,
      :summary,
      :published_at,
      :raw,
      :status,
      :fetched_at
    ])
    |> validate_required([:feed_id, :identity_key, :fetched_at])
    |> unique_constraint([:feed_id, :identity_key])
  end

  def delivery_changeset(item, attrs) do
    item
    |> cast(attrs, [:status, :delivered_at])
    |> validate_required([:status])
  end
end
