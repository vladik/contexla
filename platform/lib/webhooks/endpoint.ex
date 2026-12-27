defmodule Contexla.Platform.Webhooks.Endpoint do
  use Ecto.Schema
  import Ecto.Changeset

  alias Contexla.Platform.Types.EctoEncryptedMap

  @supported_events ~w(operation.completed operation.failed)

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "webhook_endpoints" do
    field :name, :string
    field :url, :string
    field :signing_secret, EctoEncryptedMap
    field :signing_prefix, :string
    field :events, {:array, :string}, default: []
    field :enabled, :boolean, default: true
    field :application_instance_id, :binary_id

    has_many :deliveries, Contexla.Platform.Webhooks.Delivery, foreign_key: :endpoint_id

    timestamps(type: :utc_datetime)
  end

  def changeset(endpoint, attrs) do
    endpoint
    |> cast(attrs, [
      :name,
      :url,
      :signing_secret,
      :signing_prefix,
      :events,
      :enabled,
      :application_instance_id
    ])
    |> validate_required([:url, :events, :application_instance_id])
    |> validate_format(:url, ~r/^https?:\/\/.+/, message: "must be a valid HTTP or HTTPS URL")
    |> validate_length(:events, min: 1, message: "must select at least one event")
    |> validate_events()
  end

  defp validate_events(changeset) do
    validate_change(changeset, :events, fn _, events ->
      invalid = events -- @supported_events

      if invalid == [],
        do: [],
        else: [events: "unsupported event types: #{Enum.join(invalid, ", ")}"]
    end)
  end
end
