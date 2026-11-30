defmodule Contexla.Platform.Gateway do
  @moduledoc "Dispatches fetch requests to the correct connector based on a connection's adapter_key."

  alias Contexla.Platform.Connections.Connection
  alias Contexla.Platform.Packages.Registry

  @doc "Fetch a URL using the adapter declared on the connection. Result includes :adapter_key."
  @spec fetch(url :: String.t(), connection :: Connection.t()) :: {:ok, map()} | {:error, term()}
  def fetch(url, %Connection{} = connection) do
    case Registry.fetch_gateway_connector(connection.adapter_key) do
      {:ok, definition} ->
        case definition.entry_module.fetch(url, connection) do
          {:ok, result} -> {:ok, Map.put(result, :adapter_key, connection.adapter_key)}
          error -> error
        end

      {:error, :not_found} ->
        {:error, {:unknown_connector, connection.adapter_key}}
    end
  end

  @doc "Returns the list of available connectors as [{adapter_key, label}] for use in UI selectors."
  @spec available_connectors() :: [{String.t(), String.t()}]
  def available_connectors do
    Registry.gateway_connectors()
    |> Enum.map(fn definition -> {definition.connector_key, definition.name} end)
    |> Enum.sort_by(&elem(&1, 1))
  end

  @doc "Returns the connection field specs for a given connector key."
  @spec connection_fields(String.t()) :: [map()]
  def connection_fields(connector_key) do
    case Registry.fetch_gateway_connector(connector_key) do
      {:ok, definition} -> definition.entry_module.connection_fields()
      {:error, :not_found} -> []
    end
  end
end
