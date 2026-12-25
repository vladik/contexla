defmodule Contexla.Applications.WebsiteHealth.WorkerNode do
  use Ecto.Schema
  import Ecto.Changeset

  @schema_prefix "contexla_website_health"
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "workers" do
    field :name, :string
    field :location_id, :binary_id
    field :capabilities, :map, default: %{}
    field :status, :string, default: "available"
    field :last_seen_at, :utc_datetime
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(worker, attrs) do
    worker
    |> cast(attrs, [:name, :location_id, :capabilities, :status, :last_seen_at])
    |> validate_required([:name])
    |> validate_length(:name, min: 1, max: 100)
    |> validate_inclusion(:status, ["available", "busy", "offline", "draining"])
  end
end
