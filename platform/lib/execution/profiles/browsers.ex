defmodule Contexla.Platform.Execution.Profiles.Browsers do
  import Ecto.Query

  alias Contexla.Platform.Repo
  alias Contexla.Platform.Execution.Profiles.Browser

  def list(instance_id) do
    Browser
    |> where([p], p.instance_id == ^instance_id or is_nil(p.instance_id))
    |> order_by([p], [asc: p.name])
    |> Repo.all()
  end

  def get(id) do
    case Repo.get(Browser, id) do
      nil -> {:error, :not_found}
      p -> {:ok, p}
    end
  end

  def create(attrs) do
    %Browser{} |> Browser.changeset(attrs) |> Repo.insert()
  end

  def update(profile, attrs) do
    profile |> Browser.changeset(attrs) |> Repo.update()
  end

  def delete(profile) do
    Repo.delete(profile)
  end
end
