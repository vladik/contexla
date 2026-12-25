defmodule Contexla.Platform.Execution.Profiles.Routings do
  import Ecto.Query

  alias Contexla.Platform.Repo
  alias Contexla.Platform.Execution.Profiles.Routing

  def list(instance_id) do
    Routing
    |> where([p], p.instance_id == ^instance_id)
    |> order_by([p], [asc: p.name])
    |> Repo.all()
  end

  def get(id) do
    case Repo.get(Routing, id) do
      nil -> {:error, :not_found}
      p -> {:ok, p}
    end
  end

  def create(attrs) do
    %Routing{} |> Routing.changeset(attrs) |> Repo.insert()
  end

  def update(profile, attrs) do
    profile |> Routing.changeset(attrs) |> Repo.update()
  end

  def delete(profile) do
    Repo.delete(profile)
  end
end
