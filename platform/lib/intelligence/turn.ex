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
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(turn, attrs) do
    turn
    |> cast(attrs, [:agent_session_id, :role, :content])
    |> validate_required([:agent_session_id, :role, :content])
    |> validate_inclusion(:role, ["user", "assistant"])
  end

end
