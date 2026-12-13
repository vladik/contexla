defmodule Contexla.Applications.ContentFeeder.Entry do
  @moduledoc "One content entry ingested from a Source. Identity key prevents duplicates."

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  @schema_prefix "content_feeder"

  @statuses ~w(pending delivered skipped failed)a

  schema "entries" do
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
    belongs_to :source, Contexla.Applications.ContentFeeder.Source
    timestamps(type: :utc_datetime)
  end

  def create_changeset(entry, attrs) do
    entry
    |> cast(attrs, [
      :source_id,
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
    |> validate_required([:source_id, :identity_key, :fetched_at])
    |> unique_constraint([:source_id, :identity_key])
  end

  def delivery_changeset(entry, attrs) do
    entry
    |> cast(attrs, [:status, :delivered_at])
    |> validate_required([:status])
  end
end
