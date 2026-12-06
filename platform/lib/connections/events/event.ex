defmodule Contexla.Platform.Connections.Events.Event do
  @moduledoc "One recorded event for a connection — a read, write, or circuit state change."

  use Ecto.Schema
  import Ecto.Changeset

  alias Contexla.Platform.Connections.Connection

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @type t :: %__MODULE__{}

  @valid_event_types ~w(read write circuit_open circuit_close rate_limited health_check webhook_received)

  schema "connection_events" do
    field :connector_key, :string
    field :event_type, :string
    field :outcome, :string
    field :error_code, :string
    field :duration_ms, :integer
    field :metadata, :map, default: %{}
    field :inserted_at, :utc_datetime

    belongs_to :connection, Connection
  end

  def create_changeset(event, attrs) do
    event
    |> cast(attrs, [
      :connection_id,
      :connector_key,
      :event_type,
      :outcome,
      :error_code,
      :duration_ms,
      :metadata,
      :inserted_at
    ])
    |> validate_required([:connection_id, :connector_key, :event_type, :inserted_at])
    |> validate_inclusion(:event_type, @valid_event_types)
    |> foreign_key_constraint(:connection_id)
  end
end
