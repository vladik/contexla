defmodule Contexla.Platform.Intelligence.Turns do
  import Ecto.Query, warn: false

  alias Contexla.Platform.Intelligence.Turn
  alias Contexla.Platform.Repo

  def insert(changeset), do: Repo.insert(changeset)

  def list_for_session(session_id) do
    Turn
    |> where([t], t.agent_session_id == ^session_id)
    |> order_by([t], asc: t.inserted_at)
    |> Repo.all()
  end
end
