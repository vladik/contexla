defmodule Contexla.Platform.Intelligence.Turn do
  use Ecto.Schema
  import Ecto.Changeset

  alias Contexla.Platform.Intelligence.Session

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "intelligence_turns" do
    belongs_to :agent_session, Session
    field :role, :string
    field :content, :string
    field :status, :string, default: "completed"
    timestamps(type: :utc_datetime)
  end

  def changeset(turn, attrs) do
    turn
    |> cast(attrs, [:agent_session_id, :role, :content, :status])
    |> validate_required([:agent_session_id, :role, :status])
    |> validate_inclusion(:role, ["user", "assistant"])
    |> validate_inclusion(:status, ["pending", "completed", "interrupted"])
    |> validate_content_when_completed()
    |> unique_constraint(:agent_session_id,
         name: :intelligence_turns_one_pending_assistant_per_session,
         message: "already has a pending assistant turn"
       )
  end

  defp validate_content_when_completed(changeset) do
    if get_field(changeset, :status) == "completed" do
      validate_required(changeset, [:content])
    else
      changeset
    end
  end
end
