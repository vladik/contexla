defmodule Contexla.Platform.Connections.Connection do
  @moduledoc "Schema for a configured external system connection."

  use Ecto.Schema
  import Ecto.Changeset

  alias Contexla.Platform.Types.EctoEncryptedMap

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "connections" do
    field :name, :string
    field :description, :string
    field :connector_key, :string
    field :settings, :map, default: %{}
    field :credentials, EctoEncryptedMap, default: %{}

    timestamps(type: :utc_datetime)
  end

  def changeset(connection, attrs) do
    connection
    |> cast(attrs, [:name, :description, :connector_key, :settings, :credentials])
    |> validate_required([:name, :connector_key])
    |> validate_length(:name, min: 1, max: 200)
    |> validate_length(:description, max: 500)
    |> unique_constraint(:name)
  end

end
