defmodule Contexla.Platform.Tools.Invocation do
  @moduledoc "One tracked execution of a registered Tool."

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @type t :: %__MODULE__{}

  schema "tool_invocations" do
    field :tool_id, :string
    field :tool_version, :string
    field :actor_user_id, :binary_id
    field :application_instance_id, :binary_id
    field :input, :map, default: %{}
    field :output, :map

    field :status, Ecto.Enum,
      values: [:pending, :running, :succeeded, :failed],
      default: :pending

    field :execution_status, Ecto.Enum,
      values: [
        :completed,
        :queue_timeout,
        :target_timeout,
        :worker_crashed,
        :credential_error,
        :worker_unavailable,
        :cancelled,
        :request_blocked
      ]

    field :queue_timeout_seconds, :integer
    field :worker_node, :string
    field :location_tag, :string
    field :error, :map
    field :started_at, :utc_datetime
    field :completed_at, :utc_datetime

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def create_changeset(inv, attrs) do
    inv
    |> cast(attrs, [
      :tool_id,
      :tool_version,
      :actor_user_id,
      :application_instance_id,
      :input,
      :queue_timeout_seconds
    ])
    |> validate_required([:tool_id, :tool_version, :application_instance_id, :input])
    |> put_change(:status, :pending)
  end

  def status_changeset(inv, status, extra \\ %{}) do
    inv
    |> cast(
      Map.put(extra, :status, status),
      [
        :status,
        :output,
        :error,
        :started_at,
        :completed_at,
        :execution_status,
        :worker_node,
        :location_tag
      ]
    )
    |> validate_required([:status])
  end
end
