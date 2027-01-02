defmodule Contexla.Platform.Notifications.Group do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "notification_groups" do
    field :name, :string
    field :description, :string
    field :membership_revision, :integer, default: 1

    has_many :recipients, Contexla.Platform.Notifications.Recipient, foreign_key: :group_id

    timestamps(type: :utc_datetime)
  end

  def changeset(group, attrs) do
    group
    |> cast(attrs, [:name, :description])
    |> validate_required([:name])
    |> validate_length(:name, min: 1, max: 100)
  end
end
