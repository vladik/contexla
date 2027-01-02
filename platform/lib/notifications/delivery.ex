defmodule Contexla.Platform.Notifications.Delivery do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "notification_deliveries" do
    belongs_to :event, Contexla.Platform.Notifications.Event
    has_many :attempts, Contexla.Platform.Notifications.DeliveryAttempt
    belongs_to :recipient, Contexla.Platform.Notifications.Recipient
    field :recipient_key, :binary_id
    field :destination_revision, :string
    field :destination_label, :string
    field :episode_id, :binary_id
    field :kind, Ecto.Enum, values: [:event, :opening, :recovery, :reminder, :legacy, :test]

    field :status, Ecto.Enum,
      values: [
        :pending,
        :processing,
        :retrying,
        :accepted,
        :failed,
        :exhausted,
        :suppressed,
        :uncertain
      ],
      default: :pending

    field :cycle, :integer, default: 1
    belongs_to :manual_actor, Contexla.Platform.Identity.User
    field :attempt_count, :integer, default: 0
    field :max_attempts, :integer
    field :retry_snapshot, :map
    field :claim_id, :binary_id
    field :claim_expires_at, :utc_datetime_usec
    field :next_attempt_at, :utc_datetime_usec
    field :accepted_at, :utc_datetime_usec
    field :last_reason, :string
    timestamps(type: :utc_datetime_usec)
  end
end
