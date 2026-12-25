defmodule Contexla.Applications.WebsiteHealth.Locations do
  import Ecto.Query

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.WebsiteHealth.Location

  def list do
    from(l in Location, where: l.enabled == true, order_by: [asc: l.region_code, asc: l.name])
    |> Runtime.repo!().all()
  end

  def list_all do
    from(l in Location, order_by: [asc: l.region_code, asc: l.name])
    |> Runtime.repo!().all()
  end

  def get(id) do
    case Runtime.repo!().get(Location, id) do
      nil -> {:error, :not_found}
      location -> {:ok, location}
    end
  end

  def get_by_region(region_code) do
    from(l in Location, where: l.region_code == ^region_code and l.enabled == true)
    |> Runtime.repo!().all()
  end

  def create(attrs) do
    %Location{}
    |> Location.changeset(attrs)
    |> Runtime.repo!().insert()
  end

  def update(location, attrs) do
    location
    |> Location.changeset(attrs)
    |> Runtime.repo!().update()
  end

  def disable(id) do
    case Runtime.repo!().get(Location, id) do
      nil -> {:error, :not_found}
      location ->
        location
        |> Location.changeset(%{enabled: false})
        |> Runtime.repo!().update()
    end
  end
end
