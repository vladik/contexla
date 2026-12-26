defmodule Contexla.Platform.Execution.Profiles.Sessions do
  import Ecto.Query

  alias Contexla.Platform.Repo
  alias Contexla.Platform.Execution.Profiles.Session

  def list(instance_id) do
    Session
    |> where([s], s.instance_id == ^instance_id)
    |> order_by([s], asc: s.name)
    |> Repo.all()
  end

  def get(id) do
    case Repo.get(Session, id) do
      nil -> {:error, :not_found}
      s -> {:ok, s}
    end
  end

  def create(attrs) do
    %Session{} |> Session.changeset(attrs) |> Repo.insert()
  end

  def update(session, attrs) do
    session |> Session.changeset(attrs) |> Repo.update()
  end

  def delete(session) do
    Repo.delete(session)
  end
end
