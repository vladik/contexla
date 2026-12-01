defmodule Contexla.Platform.Connections.Gateway.SessionSupervisor do
  use DynamicSupervisor

  def start_link(opts \\ []) do
    DynamicSupervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    DynamicSupervisor.init(strategy: :one_for_one)
  end

  def start_session(connection, connector_module) do
    child_spec = {
      Contexla.Platform.Connections.Gateway.Session,
      connection: connection, connector_module: connector_module
    }

    DynamicSupervisor.start_child(__MODULE__, child_spec)
  end

  def terminate_session(pid) when is_pid(pid) do
    DynamicSupervisor.terminate_child(__MODULE__, pid)
  end
end
