defmodule Contexla.Platform.Connections.Connection do
  @moduledoc "Schema for a configured external system connection."

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "connections" do
    field :name, :string
    field :description, :string
    field :connector_key, :string
    field :settings, :map, default: %{}
    # Transient runtime-only map — never persisted after migration. The DB column
    # is preserved for the migration rollback window; ordinary Repo loads skip it.
    field :credentials, :map, virtual: true, default: %{}

    timestamps(type: :utc_datetime)
  end

  def changeset(connection, attrs) do
    connection
    |> cast(attrs, [:name, :description, :connector_key, :settings])
    |> validate_required([:name, :connector_key])
    |> validate_length(:name, min: 1, max: 200)
    |> validate_length(:description, max: 500)
    |> unique_constraint(:name)
  end
end
