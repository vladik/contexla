defmodule Contexla.Platform.Connections do
  import Ecto.Query

  alias Contexla.Platform.Accounts.Scope
  alias Contexla.Platform.AuditLog
  alias Contexla.Platform.Repo
  alias Contexla.Platform.Connections.Connection
  alias Contexla.Platform.Connections.Gateway.{Guard, Sessions}

  def list_connections do
    Repo.all(from c in Connection, order_by: [asc: c.name])
  end

  def get_connection!(id), do: Repo.get!(Connection, id)

  def fetch_connection(id) do
    case Repo.get(Connection, id) do
      nil -> {:error, :not_found}
      connection -> {:ok, connection}
    end
  end

  def create_connection(%Scope{} = scope, attrs) do
    result =
      %Connection{}
      |> Connection.changeset(attrs)
      |> Repo.insert()

    with {:ok, connection} <- result do
      _ =
        AuditLog.record(scope, %{
          action: "connection.created",
          resource_type: "connection",
          resource_id: connection.id,
          metadata: %{"connector_key" => connection.connector_key}
        })

      {:ok, connection}
    end
  end

  def update_connection(%Scope{} = scope, %Connection{} = connection, attrs) do
    result =
      connection
      |> Connection.changeset(attrs)
      |> Repo.update()

    with {:ok, updated} <- result do
      Sessions.close(updated.id)
      Guard.reset(updated.id)

      _ =
        AuditLog.record(scope, %{
          action: "connection.updated",
          resource_type: "connection",
          resource_id: updated.id,
          metadata: %{"connector_key" => updated.connector_key}
        })

      {:ok, updated}
    end
  end

  def delete_connection(%Scope{} = scope, %Connection{} = connection) do
    with {:ok, deleted} <- Repo.delete(connection) do
      Sessions.close(deleted.id)
      Guard.reset(deleted.id)

      _ =
        AuditLog.record(scope, %{
          action: "connection.deleted",
          resource_type: "connection",
          resource_id: deleted.id,
          metadata: %{"connector_key" => deleted.connector_key}
        })

      {:ok, deleted}
    end
  end

  def change_connection(%Connection{} = connection, attrs \\ %{}) do
    Connection.changeset(connection, attrs)
  end

  @doc "System-level credential update, e.g. from OAuth token exchange — no audit."
  def store_credentials(%Connection{} = connection, credentials) when is_map(credentials) do
    merged = Map.merge(connection.credentials || %{}, credentials)

    result =
      connection
      |> Connection.changeset(%{"credentials" => merged})
      |> Repo.update()

    with {:ok, updated} <- result do
      Sessions.close(updated.id)
      Guard.reset(updated.id)
      {:ok, updated}
    end
  end
end
