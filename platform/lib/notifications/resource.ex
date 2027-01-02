defmodule Contexla.Platform.Notifications.Resource do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  alias Contexla.Platform.Applications.Instance
  alias Contexla.Platform.Notifications.{Group, Policy}

  schema "notification_resources" do
    field :scope, Ecto.Enum, values: [:application, :platform]
    field :owner_key, :string
    field :source_type, :string
    field :source_id, :string
    belongs_to :instance, Instance
    belongs_to :target_instance, Instance
    belongs_to :group, Group
    belongs_to :policy, Policy
    field :overrides, :map, default: %{}
    field :capabilities, :map, default: %{}
    field :authority, Ecto.Enum, values: [:central, :legacy], default: :central
    field :status, Ecto.Enum, values: [:active, :inactive, :retired], default: :active
    field :revision, :integer, default: 1
    field :routing_revision, :integer, default: 1
    field :routing_changed_at, :utc_datetime_usec
    field :activated_at, :utc_datetime_usec
    field :migration_note, :string
    timestamps(type: :utc_datetime_usec)
  end
end
