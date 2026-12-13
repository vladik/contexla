defmodule Contexla.Applications.ContentFeeder.Feed do
  @moduledoc "A configured content source that is fetched on a schedule."

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  @schema_prefix "content_feeder"

  @source_types ~w(rss atom json)a
  @statuses ~w(active paused)a

  schema "feeds" do
    field :application_instance_id, :binary_id
    field :name, :string
    field :url, :string
    field :source_type, Ecto.Enum, values: @source_types, default: :rss
    field :status, Ecto.Enum, values: @statuses, default: :active
    field :destination_connection_id, :binary_id
    field :cron_expression, :string
    field :item_count, :integer, default: 0
    field :last_fetched_at, :utc_datetime
    field :settings, :map, default: %{}
    has_many :items, Contexla.Applications.ContentFeeder.FeedItem
    has_many :runs, Contexla.Applications.ContentFeeder.Run
    timestamps(type: :utc_datetime)
  end

  def create_changeset(feed, attrs) do
    feed
    |> cast(attrs, [
      :application_instance_id,
      :name,
      :url,
      :source_type,
      :status,
      :destination_connection_id,
      :cron_expression,
      :settings
    ])
    |> validate_required([:application_instance_id, :name, :url, :source_type])
    |> validate_length(:name, min: 1, max: 255)
    |> validate_format(:url, ~r/^https?:\/\/.+/)
    |> unique_constraint([:application_instance_id, :name])
  end

  def status_changeset(feed, attrs) do
    feed
    |> cast(attrs, [:status, :last_fetched_at, :item_count])
    |> validate_required([:status])
  end
end
