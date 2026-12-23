defmodule Contexla.Platform.Connections.WebhookSubscriptions do
  @moduledoc "Persistence and query layer for webhook subscriptions on a Connection."

  import Ecto.Query, warn: false

  alias Contexla.Platform.Connections.Subscription
  alias Contexla.Platform.Repo

  def list_for_connection(connection_id) do
    Subscription
    |> where([s], s.connection_id == ^connection_id and s.enabled == true)
    |> Repo.all()
  end

  def list_all_for_connection(connection_id) do
    Subscription
    |> where([s], s.connection_id == ^connection_id)
    |> order_by([s], asc: s.inserted_at)
    |> Repo.all()
  end

  def create(connection_id, attrs) do
    %Subscription{}
    |> Subscription.changeset(Map.put(attrs, :connection_id, connection_id))
    |> Repo.insert()
  end

  def delete(id, connection_id) do
    case Repo.get_by(Subscription, id: id, connection_id: connection_id) do
      nil -> {:error, :not_found}
      sub -> Repo.delete(sub)
    end
  end

  def toggle(id, connection_id, enabled) do
    case Repo.get_by(Subscription, id: id, connection_id: connection_id) do
      nil -> {:error, :not_found}
      sub -> sub |> Subscription.changeset(%{enabled: enabled}) |> Repo.update()
    end
  end
end
