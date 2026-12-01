defmodule Contexla.Platform.Connections.Gateway.Session do
  use GenServer
  require Logger

  def start_link(opts) do
    connection = Keyword.fetch!(opts, :connection)
    connector_module = Keyword.fetch!(opts, :connector_module)
    GenServer.start_link(__MODULE__, {connection, connector_module})
  end

  def get_state(pid), do: GenServer.call(pid, :get_state)

  @impl true
  def init({connection, connector_module}) do
    case connector_module.open_connection(connection) do
      {:ok, state} ->
        {:ok, %{connector_module: connector_module, state: state}}

      {:error, reason} ->
        Logger.warning("Session open failed for connection #{connection.id}: #{inspect(reason)}")
        {:stop, {:open_failed, reason}}
    end
  end

  @impl true
  def handle_call(:get_state, _from, %{state: state} = data) do
    {:reply, state, data}
  end

  @impl true
  def terminate(_reason, %{connector_module: connector_module, state: state}) do
    if function_exported?(connector_module, :close_connection, 1) do
      connector_module.close_connection(state)
    end

    :ok
  end
end
