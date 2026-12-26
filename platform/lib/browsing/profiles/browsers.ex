defmodule Contexla.Platform.Browsing.Profiles.Browsers do
  import Ecto.Query

  alias Contexla.Platform.Repo
  alias Contexla.Platform.Browsing.Profiles.Browser

  def list do
    Browser
    |> order_by([p], asc: p.name)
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
