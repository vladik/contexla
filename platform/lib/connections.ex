defmodule Contexla.Platform.Connections do
  import Ecto.Query

  alias Contexla.Platform.Repo
  alias Contexla.Platform.Connections.Connection
  alias Contexla.Platform.Connections.Gateway.{Guard, Sessions}

  def list_connections do
    Repo.all(from c in Connection, order_by: [asc: c.name])
  end

  def get_connection!(id), do: Repo.get!(Connection, id)

  def create_connection(attrs) do
    %Connection{}
    |> Connection.changeset(attrs)
    |> Repo.insert()
  end

  def update_connection(%Connection{} = connection, attrs) do
    result =
      connection
      |> Connection.changeset(attrs)
      |> Repo.update()

    with {:ok, updated} <- result do
      Sessions.close(updated.id)
      Guard.reset(updated.id)
      {:ok, updated}
    end
  end

  def delete_connection(%Connection{} = connection) do
    with {:ok, deleted} <- Repo.delete(connection) do
      Sessions.close(deleted.id)
      Guard.reset(deleted.id)
      {:ok, deleted}
    end
  end

  def change_connection(%Connection{} = connection, attrs \\ %{}) do
    Connection.changeset(connection, attrs)
  end
end
