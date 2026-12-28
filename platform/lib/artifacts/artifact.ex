defmodule Contexla.Platform.Artifacts.Artifact do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "artifacts" do
    field :resource_type, :string
    field :resource_id, :string
    field :application_instance_id, :binary_id
    field :object_key, :string
    field :filename, :string
    field :content_type, :string
    field :size_bytes, :integer
    field :sha256, :string
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def insert_changeset(attrs) do
    %__MODULE__{}
    |> cast(attrs, [
      :resource_type,
      :resource_id,
      :application_instance_id,
      :object_key,
      :filename,
      :content_type,
      :size_bytes,
      :sha256
    ])
    |> validate_required([
      :resource_type,
      :resource_id,
      :object_key,
      :filename,
      :content_type,
      :size_bytes,
      :sha256
    ])
    |> unique_constraint(:object_key)
  end
end
