defmodule Contexla.Platform.Execution.Profiles.Identities do
  import Ecto.Query

  alias Contexla.Platform.Repo
  alias Contexla.Platform.Execution.Profiles.Identity

  def list(instance_id) do
    Identity
    |> where([p], p.instance_id == ^instance_id)
    |> order_by([p], [asc: p.name])
    |> Repo.all()
  end

  def get(id) do
    case Repo.get(Identity, id) do
      nil -> {:error, :not_found}
      p -> {:ok, p}
    end
  end

  def create(attrs) do
    %Identity{} |> Identity.changeset(attrs) |> Repo.insert()
  end

  def update(identity, attrs) do
    identity |> Identity.changeset(attrs) |> Repo.update()
  end

  def delete(identity) do
    Repo.delete(identity)
  end
end
