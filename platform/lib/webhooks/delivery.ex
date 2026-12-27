defmodule Contexla.Platform.Webhooks.Delivery do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "webhook_deliveries" do
    field :event_type, :string
    field :operation_run_id, :binary_id
    field :status, :string, default: "pending"
    field :attempt_count, :integer, default: 0
    field :response_status, :integer
    field :error, :string
    field :attempted_at, :utc_datetime
    field :endpoint_id, :binary_id

    belongs_to :endpoint, Contexla.Platform.Webhooks.Endpoint,
      foreign_key: :endpoint_id,
      define_field: false

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(delivery, attrs) do
    delivery
    |> cast(attrs, [
      :endpoint_id,
      :event_type,
      :operation_run_id,
      :status,
      :attempt_count,
      :response_status,
      :error,
      :attempted_at
    ])
    |> validate_required([:endpoint_id, :event_type])
  end
end
