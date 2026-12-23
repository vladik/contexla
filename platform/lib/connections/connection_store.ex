defmodule Contexla.Platform.Connections.ConnectionStore do
  @moduledoc "Persistence layer for Connection records."

  import Ecto.Query, warn: false

  alias Contexla.Platform.Connections.Connection
  alias Contexla.Platform.Repo

  def list_all do
    Repo.all(from c in Connection, order_by: [asc: c.name])
  end

  def get!(id), do: Repo.get!(Connection, id)

  def get(id), do: Repo.get(Connection, id)

  def insert(changeset), do: Repo.insert(changeset)

  def update(changeset), do: Repo.update(changeset)

  def delete(%Connection{} = connection), do: Repo.delete(connection)

  def update_credentials(%Connection{} = connection, merged_creds) do
    connection
    |> Connection.changeset(%{"credentials" => merged_creds})
    |> Repo.update()
  end
end
