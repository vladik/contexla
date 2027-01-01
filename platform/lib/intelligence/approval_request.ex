defmodule Contexla.Platform.Intelligence.ApprovalRequest do
  use Ecto.Schema
  import Ecto.Changeset

  alias Contexla.Platform.Applications.Instance
  alias Contexla.Platform.Identity.User
  alias Contexla.Platform.Intelligence.{Session, Turn}
  alias Contexla.Platform.Operations.Run

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "intelligence_approval_requests" do
    belongs_to :requested_by_user, User
    belongs_to :agent_session, Session
    belongs_to :turn, Turn
    belongs_to :resolved_by_user, User
    belongs_to :instance, Instance
    belongs_to :operation_run, Run, foreign_key: :run_id
    field :operation_id, :string
    field :application_version, :string
    field :input, :map, default: %{}
    field :status, :string, default: "pending"
    field :resolved_at, :utc_datetime
    field :execution_note, :string
    field :api_token_id, :binary_id
    timestamps(type: :utc_datetime)
  end

  def changeset(request, attrs) do
    request
    |> cast(attrs, [
      :requested_by_user_id,
      :agent_session_id,
      :turn_id,
      :instance_id,
      :operation_id,
      :application_version,
      :input,
      :status,
      :resolved_by_user_id,
      :resolved_at,
      :run_id,
      :execution_note,
      :api_token_id
    ])
    |> validate_required([:requested_by_user_id, :instance_id, :operation_id, :input])
    |> validate_inclusion(:status, ["pending", "approved", "rejected"])
  end
end
