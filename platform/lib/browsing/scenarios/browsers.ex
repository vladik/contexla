defmodule Contexla.Platform.Browsing.Scenarios.Browsers do
  import Ecto.Query

  alias Contexla.Platform.Repo
  alias Contexla.Platform.Browsing.Scenarios.Browser

  def list do
    Browser
    |> order_by([s], asc: s.name)
    |> Repo.all()
  end

  def get(id) do
    case Repo.get(Browser, id) do
      nil -> {:error, :not_found}
      s -> {:ok, s}
    end
  end

  def create(attrs) do
    %Browser{} |> Browser.changeset(attrs) |> Repo.insert()
  end

  def update(scenario, attrs) do
    scenario |> Browser.update_changeset(attrs) |> Repo.update()
  end

  def delete(scenario) do
    Repo.delete(scenario)
  end
end
