defmodule Contexla.Platform.Notifications.DeliveryAttempt do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "notification_delivery_attempts" do
    belongs_to :delivery, Contexla.Platform.Notifications.Delivery
    belongs_to :actor_user, Contexla.Platform.Identity.User
    field :cycle, :integer
    field :number, :integer
    field :origin, Ecto.Enum, values: [:automatic, :manual]
    field :claimed_at, :utc_datetime_usec
    field :finished_at, :utc_datetime_usec
    field :duration_ms, :integer

    field :outcome, Ecto.Enum,
      values: [:accepted, :transient_failure, :permanent_failure, :uncertain, :suppressed]

    field :transport_status, :integer
    field :reason, :string
  end
end
