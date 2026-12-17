defmodule Contexla.Applications.WebsiteHealth.Page do
  use Ecto.Schema
  import Ecto.Changeset

  @schema_prefix "contexla_website_health"
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "pages" do
    field :instance_id, :binary_id
    field :name, :string
    field :connection_id, :string
    field :path, :string
    field :url, :string
    field :rules, {:array, :map}, default: []
    field :location, :string
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(page, attrs) do
    page
    |> cast(attrs, [:instance_id, :name, :connection_id, :path, :url, :rules, :location])
    |> validate_required([:instance_id, :name, :connection_id, :path])
    |> validate_length(:name, min: 1, max: 200)
    |> validate_length(:path, min: 1, max: 1000)
  end
end
