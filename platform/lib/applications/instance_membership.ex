defmodule Contexla.Platform.Applications.InstanceMembership do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "instance_memberships" do
    field :role, Ecto.Enum, values: [:owner, :editor, :viewer], default: :viewer
    belongs_to :application_instance, Contexla.Platform.Applications.ApplicationInstance
    belongs_to :user, Contexla.Platform.Accounts.User
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(membership, attrs) do
    membership
    |> cast(attrs, [:application_instance_id, :user_id, :role])
    |> validate_required([:application_instance_id, :user_id, :role])
    |> unique_constraint([:application_instance_id, :user_id])
  end
end
