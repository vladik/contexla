defmodule Contexla.Platform.OutboundWebhooks.Endpoint do
  use Ecto.Schema
  import Ecto.Changeset

  alias Contexla.Platform.Connections.EncryptedMap

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "outbound_webhook_endpoints" do
    field :name, :string
    field :url, :string
    field :signing_secret, EncryptedMap
    field :signing_prefix, :string
    field :events, {:array, :string}, default: []
    field :enabled, :boolean, default: true
    field :application_instance_id, :binary_id

    has_many :deliveries, Contexla.Platform.OutboundWebhooks.Delivery,
      foreign_key: :endpoint_id

    timestamps(type: :utc_datetime)
  end

  def changeset(endpoint, attrs) do
    endpoint
    |> cast(attrs, [:name, :url, :signing_secret, :signing_prefix, :events, :enabled, :application_instance_id])
    |> validate_required([:url, :events, :application_instance_id])
    |> validate_format(:url, ~r/^https?:\/\/.+/, message: "must be a valid HTTP or HTTPS URL")
    |> validate_length(:events, min: 1, message: "must select at least one event")
  end
end
