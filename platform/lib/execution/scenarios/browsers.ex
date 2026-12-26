defmodule Contexla.Platform.Execution.Scenarios.Browsers do
  import Ecto.Query

  alias Contexla.Platform.Repo
  alias Contexla.Platform.Execution.Scenarios.Browser

  def list(instance_id) do
    Browser
    |> where([s], s.instance_id == ^instance_id)
    |> order_by([s], asc: s.name)
    |> Repo.all()
  end

  def get(instance_id, id) do
    case Repo.get_by(Browser, id: id, instance_id: instance_id) do
      nil -> {:error, :not_found}
      s -> {:ok, s}
    end
  end

  def create(instance_id, attrs) do
    %Browser{}
    |> Browser.changeset(Map.put(attrs, "instance_id", instance_id))
    |> Repo.insert()
  end

  def update(scenario, attrs) do
    scenario
    |> Browser.update_changeset(attrs)
    |> Repo.update()
  end

  def delete(scenario) do
    Repo.delete(scenario)
  end
end
