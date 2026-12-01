defmodule Contexla.Platform.Connections.Gateway do
  @moduledoc """
  Dispatches read/write requests to the correct connector for a given Connection record.

  For stateful connectors (those implementing `open_connection/1`), a supervised session
  process is reused across requests. For stateless connectors the connection record itself
  is passed as state so credentials remain accessible to the connector.
  """

  alias Contexla.Platform.Connections.Connection
  alias Contexla.Platform.Connections.Gateway.Sessions
  alias Contexla.Platform.Packages.Registry

  @doc "Read using the connector declared on the connection. Result includes :connector_key."
  @spec read(params :: map(), connection :: Connection.t()) :: {:ok, map()} | {:error, term()}
  def read(%{endpoint: _} = params, %Connection{} = connection) do
    with {:ok, definition} <- Registry.fetch_connector(connection.connector_key),
         {:ok, state} <- Sessions.get_or_open(connection, definition.entry_module) do
      effective_state = if is_nil(state), do: connection, else: state

      case definition.entry_module.read(params, effective_state) do
        {:ok, result} -> {:ok, Map.put(result, :connector_key, connection.connector_key)}
        error -> error
      end
    else
      {:error, :not_found} -> {:error, {:unknown_connector, connection.connector_key}}
      error -> error
    end
  end

  @doc "Tests connectivity for a connection without opening a persistent session."
  @spec test_connection(Connection.t()) :: :ok | {:error, term()}
  def test_connection(%Connection{} = connection) do
    case Registry.fetch_connector(connection.connector_key) do
      {:ok, definition} ->
        mod = definition.entry_module

        cond do
          function_exported?(mod, :test_connection, 1) ->
            mod.test_connection(connection)

          function_exported?(mod, :open_connection, 1) ->
            with {:ok, state} <- mod.open_connection(connection) do
              if function_exported?(mod, :close_connection, 1), do: mod.close_connection(state)
              :ok
            end

          true ->
            :ok
        end

      {:error, :not_found} ->
        {:error, {:unknown_connector, connection.connector_key}}
    end
  end

  @doc "Returns available connectors as [{connector_key, label}] for use in UI selectors."
  @spec available_connectors() :: [{String.t(), String.t()}]
  def available_connectors do
    Registry.connectors()
    |> Enum.map(fn definition -> {definition.connector_key, definition.name} end)
    |> Enum.sort_by(&elem(&1, 1))
  end

  @doc "Returns the connection field specs for a given connector key."
  @spec connection_fields(String.t()) :: [map()]
  def connection_fields(connector_key) do
    case Registry.fetch_connector(connector_key) do
      {:ok, definition} -> definition.entry_module.connection_fields()
      {:error, :not_found} -> []
    end
  end
end
