defmodule Contexla.Platform.Applications.Membership do
  use Ecto.Schema
  import Ecto.Changeset

  alias Contexla.Platform.Accounts.User
  alias Contexla.Platform.Applications.Instance

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "application_memberships" do
    field :role, Ecto.Enum, values: [:owner, :editor, :viewer], default: :viewer
    belongs_to :application_instance, Instance
    belongs_to :user, User
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(membership, attrs) do
    membership
    |> cast(attrs, [:application_instance_id, :user_id, :role])
    |> validate_required([:application_instance_id, :user_id, :role])
    |> unique_constraint([:application_instance_id, :user_id])
  end

end
