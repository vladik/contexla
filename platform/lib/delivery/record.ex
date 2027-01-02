defmodule Contexla.Platform.Delivery.Record do
  use Ecto.Schema
  import Ecto.Query

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "deliveries" do
    field :resource_type, :string
    field :resource_id, :binary_id
    field :destination_type, :string
    field :destination_id, :binary_id
    field :destination_revision, :string
    field :destination_label, :string
    field :correlation_id, :binary_id
    field :purpose, :string
    field :message_at, :utc_datetime

    has_many :attempts, Contexla.Platform.Delivery.Attempt, foreign_key: :delivery_id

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
    field :legacy_attempt_count, :integer
    field :max_attempts, :integer
    field :retry_snapshot, :map
    field :claim_id, :binary_id
    field :claim_expires_at, :utc_datetime_usec
    field :next_attempt_at, :utc_datetime_usec
    field :accepted_at, :utc_datetime_usec
    field :last_reason, :string
    field :last_transport_status, :integer
    timestamps(type: :utc_datetime_usec)
  end

  def for_resource(type), do: from(d in __MODULE__, where: d.resource_type == ^type)
end
