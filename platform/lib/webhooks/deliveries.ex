defmodule Contexla.Platform.Webhooks.Deliveries do
  import Ecto.Query, warn: false

  alias Contexla.Platform.Webhooks.Delivery
  alias Contexla.Platform.Repo

  def list_for_endpoint(endpoint_id, limit \\ 50) do
    Delivery
    |> where([d], d.endpoint_id == ^endpoint_id)
    |> order_by([d], desc: d.inserted_at)
    |> limit(^limit)
    |> Repo.all()
  end

  def insert(attrs) do
    %Delivery{}
    |> Delivery.changeset(attrs)
    |> Repo.insert()
  end

  def get_by_id(id), do: Repo.get(Delivery, id)

  def update(%Delivery{} = delivery, attrs) do
    delivery
    |> Delivery.changeset(attrs)
    |> Repo.update()
  end
end
