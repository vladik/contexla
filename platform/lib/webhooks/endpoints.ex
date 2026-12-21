defmodule Contexla.Platform.Webhooks.Endpoints do
  import Ecto.Query, warn: false

  alias Contexla.Platform.Webhooks.Endpoint
  alias Contexla.Platform.Repo

  def list_for_instance(instance_id) do
    Endpoint
    |> where([e], e.application_instance_id == ^instance_id)
    |> order_by([e], asc: e.inserted_at)
    |> Repo.all()
  end

  def list_enabled_for_instance(instance_id) do
    Endpoint
    |> where([e], e.application_instance_id == ^instance_id and e.enabled == true)
    |> Repo.all()
  end

  def insert(attrs) do
    %Endpoint{}
    |> Endpoint.changeset(attrs)
    |> Repo.insert()
  end

  def update(%Endpoint{} = endpoint, attrs) do
    endpoint
    |> Endpoint.changeset(attrs)
    |> Repo.update()
  end

  def get_by_id(id), do: Repo.get(Endpoint, id)

  def get_by(id, instance_id) do
    Repo.get_by(Endpoint, id: id, application_instance_id: instance_id)
  end

  def delete(%Endpoint{} = endpoint), do: Repo.delete(endpoint)
end
