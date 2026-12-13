defmodule Contexla.Applications.ContentFeeder.Source do
  @moduledoc "A configured content source pulled on a schedule."

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  @schema_prefix "content_feeder"

  @source_types ~w(rss atom json)a
  @statuses ~w(active paused)a

  schema "sources" do
    field :application_instance_id, :binary_id
    field :name, :string
    field :url, :string
    field :source_type, Ecto.Enum, values: @source_types, default: :rss
    field :status, Ecto.Enum, values: @statuses, default: :active
    field :source_connection_id, :binary_id
    field :destination_connection_id, :binary_id
    field :cron_expression, :string
    field :entry_count, :integer, default: 0
    field :last_fetched_at, :utc_datetime
    field :settings, :map, default: %{}
    has_many :entries, Contexla.Applications.ContentFeeder.Entry
    has_many :runs, Contexla.Applications.ContentFeeder.Run
    timestamps(type: :utc_datetime)
  end

  def create_changeset(source, attrs) do
    source
    |> cast(attrs, [
      :application_instance_id,
      :name,
      :url,
      :source_type,
      :status,
      :source_connection_id,
      :destination_connection_id,
      :cron_expression,
      :settings
    ])
    |> validate_required([:application_instance_id, :name, :url, :source_type])
    |> validate_length(:name, min: 1, max: 255)
    |> validate_format(:url, ~r/^https?:\/\/.+/)
    |> unique_constraint([:application_instance_id, :name])
  end

  def status_changeset(source, attrs) do
    source
    |> cast(attrs, [:status, :last_fetched_at, :entry_count])
    |> validate_required([:status])
  end
end
