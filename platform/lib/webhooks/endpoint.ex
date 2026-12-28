defmodule Contexla.Platform.Webhooks.Endpoint do
  use Ecto.Schema
  import Ecto.Changeset

  @supported_events ~w(operation.completed operation.failed)

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  # url and signing_secret columns exist in the DB (Phase 5 migration left them
  # nullable) but are not part of the schema. Real values live exclusively in the
  # Secrets domain. These columns will be dropped in the Phase 6 cleanup migration
  # (priv/repo/cleanup_migrations/20261229000003).

  schema "webhook_endpoints" do
    field :name, :string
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
      :signing_prefix,
      :events,
      :enabled,
      :application_instance_id
    ])
    |> validate_required([:events, :application_instance_id])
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
