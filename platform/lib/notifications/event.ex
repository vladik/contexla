defmodule Contexla.Platform.Notifications.Event do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "notification_events" do
    belongs_to :resource, Contexla.Platform.Notifications.Resource
    field :routed_key, :string
    field :occurrence_key, :string

    field :kind, Ecto.Enum,
      values: [:event, :report, :opening, :recovery, :reminder, :legacy, :test]

    field :source_snapshot, :map
    field :instance_key, :binary_id
    field :group_key, :binary_id
    field :policy_snapshot, :map
    field :episode_id, :binary_id
    field :condition_key, :string
    field :occurred_at, :utc_datetime_usec
    field :accepted_at, :utc_datetime_usec
    field :fingerprint, :binary
    field :content, :map

    field :legacy_payload, Contexla.Platform.Secrets.EncryptedMap,
      load_in_query: false,
      redact: true

    field :routing_stamp, :map

    field :status, Ecto.Enum,
      values: [:pending, :targeted, :suppressed, :coalesced, :rejected, :uncertain],
      default: :pending

    field :reason, :string
    timestamps(type: :utc_datetime_usec)
  end
end
