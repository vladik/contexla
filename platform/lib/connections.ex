defmodule Contexla.Platform.Connections do
  alias Contexla.Platform.Identity.UserContext
  alias Contexla.Platform.AuditLog
  alias Contexla.Platform.Connections.Connection
  alias Contexla.Platform.Connections.Connections, as: ConnectionStore
  alias Contexla.Platform.Connections.Gateway.{Guard, Sessions}

  def list_connections, do: ConnectionStore.list_all()

  def get_connection!(id), do: ConnectionStore.get!(id)

  def fetch_connection(id) do
    case ConnectionStore.get(id) do
      nil -> {:error, :not_found}
      connection -> {:ok, connection}
    end
  end

  def create_connection(%UserContext{} = scope, attrs) do
    changeset = %Connection{} |> Connection.changeset(attrs)

    case ConnectionStore.insert(changeset) do
      {:ok, connection} = result ->
        _ =
          AuditLog.record(scope, %{
            action: "connection.created",
            resource_type: "connection",
            resource_id: connection.id,
            metadata: %{"connector_key" => connection.connector_key}
          })

        result

      error ->
        error
    end
  end

  def update_connection(%UserContext{} = scope, %Connection{} = connection, attrs) do
    changeset = connection |> Connection.changeset(attrs)

    case ConnectionStore.update(changeset) do
      {:ok, updated} = result ->
        Sessions.close(updated.id)
        Guard.reset(updated.id)

        _ =
          AuditLog.record(scope, %{
            action: "connection.updated",
            resource_type: "connection",
            resource_id: updated.id,
            metadata: %{"connector_key" => updated.connector_key}
          })

        result

      error ->
        error
    end
  end

  def delete_connection(%UserContext{} = scope, %Connection{} = connection) do
    case ConnectionStore.delete(connection) do
      {:ok, deleted} = result ->
        Sessions.close(deleted.id)
        Guard.reset(deleted.id)

        _ =
          AuditLog.record(scope, %{
            action: "connection.deleted",
            resource_type: "connection",
            resource_id: deleted.id,
            metadata: %{"connector_key" => deleted.connector_key}
          })

        result

      error ->
        error
    end
  end

  def change_connection(%Connection{} = connection, attrs \\ %{}) do
    Connection.changeset(connection, attrs)
  end

  @doc "System-level credential update, e.g. from OAuth token exchange — no audit."
  def store_credentials(%Connection{} = connection, credentials) when is_map(credentials) do
    merged = Map.merge(connection.credentials || %{}, credentials)

    case ConnectionStore.update_credentials(connection, merged) do
      {:ok, updated} = result ->
        Sessions.close(updated.id)
        Guard.reset(updated.id)
        result

      error ->
        error
    end
  end
end
