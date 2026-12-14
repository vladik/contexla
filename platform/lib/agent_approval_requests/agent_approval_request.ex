defmodule Contexla.Platform.AgentApprovalRequests.AgentApprovalRequest do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "agent_approval_requests" do
    belongs_to :requested_by_user, Contexla.Platform.Accounts.User
    belongs_to :agent_session, Contexla.Platform.AgentSessions.AgentSession
    belongs_to :resolved_by_user, Contexla.Platform.Accounts.User
    field :instance_id, :binary_id
    field :operation_id, :string
    field :input, :map, default: %{}
    field :status, :string, default: "pending"
    field :resolved_at, :utc_datetime
    field :run_id, :binary_id
    timestamps(type: :utc_datetime)
  end

  def changeset(request, attrs) do
    request
    |> cast(attrs, [
      :requested_by_user_id,
      :agent_session_id,
      :instance_id,
      :operation_id,
      :input,
      :status,
      :resolved_by_user_id,
      :resolved_at,
      :run_id
    ])
    |> validate_required([:requested_by_user_id, :instance_id, :operation_id, :input])
    |> validate_inclusion(:status, ["pending", "approved", "rejected"])
  end
end
