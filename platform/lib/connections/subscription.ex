defmodule Contexla.Platform.Connections.Subscription do
  @moduledoc "Links a Connection's inbound webhook to an Operation on an Application Instance."

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "connection_subscriptions" do
    field :connection_id, :binary_id
    field :application_instance_id, :binary_id
    field :operation_id, :string
    field :enabled, :boolean, default: true
    field :notification_group_id, :binary_id

    timestamps(type: :utc_datetime)
  end

  def changeset(subscription, attrs) do
    subscription
    |> cast(attrs, [
      :connection_id,
      :application_instance_id,
      :operation_id,
      :enabled,
      :notification_group_id
    ])
    |> validate_required([:connection_id, :application_instance_id, :operation_id])
  end
end
