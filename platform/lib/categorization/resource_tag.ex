defmodule Contexla.Platform.Categorization.ResourceTag do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @supported_types ["application_instance"]

  schema "resource_tags" do
    field :tag_id, :binary_id
    field :resource_type, :string
    field :resource_id, :string

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(resource_tag, attrs) do
    resource_tag
    |> cast(attrs, [:tag_id, :resource_type, :resource_id])
    |> validate_required([:tag_id, :resource_type, :resource_id])
    |> validate_inclusion(:resource_type, @supported_types, message: "is not a supported type")
    |> validate_length(:resource_id, min: 1, max: 200)
    |> unique_constraint([:resource_type, :resource_id, :tag_id],
      name: :resource_tags_resource_type_resource_id_tag_id_index
    )
    |> foreign_key_constraint(:tag_id)
  end
end
