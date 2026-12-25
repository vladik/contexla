defmodule Contexla.Applications.WebsiteHealth.Location do
  use Ecto.Schema
  import Ecto.Changeset

  @schema_prefix "contexla_website_health"
  @primary_key {:id, :binary_id, autogenerate: true}

  schema "locations" do
    field :name, :string
    field :region_code, :string
    field :display_name, :string
    field :capabilities, :map, default: %{}
    field :enabled, :boolean, default: true
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(location, attrs) do
    location
    |> cast(attrs, [:name, :region_code, :display_name, :capabilities, :enabled])
    |> validate_required([:name])
    |> validate_length(:name, min: 1, max: 100)
  end
end
