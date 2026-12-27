defmodule Contexla.Platform.Secrets.Usage do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "secret_usages" do
    field :secret_id, :binary_id
    field :resource_kind, :string
    field :resource_id, :string
    field :slot, :string
    field :created_by_user_id, :binary_id

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(usage, attrs) do
    usage
    |> cast(attrs, [:secret_id, :resource_kind, :resource_id, :slot, :created_by_user_id])
    |> validate_required([:secret_id, :resource_kind, :resource_id, :slot])
    |> validate_length(:resource_kind, min: 1, max: 100)
    |> validate_length(:resource_id, min: 1, max: 200)
    |> validate_length(:slot, min: 1, max: 100)
    |> unique_constraint([:resource_kind, :resource_id, :slot],
      name: :secret_usages_resource_kind_resource_id_slot_index
    )
    |> foreign_key_constraint(:secret_id)
  end
end
