defmodule Contexla.Platform.Connections.Gateway.SessionSupervisor do
  @moduledoc "DynamicSupervisor for per-Connection Session processes."

  use DynamicSupervisor

  alias Contexla.Platform.Connections.Gateway.Session

  def start_link(opts \\ []) do
    DynamicSupervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    DynamicSupervisor.init(strategy: :one_for_one)
  end

  def start_session(connection, definition) do
    child_spec = %{
      id: {Session, connection.id},
      start:
        {Session, :start_link,
         [
           [
             connection: connection,
             connector_module: definition.entry_module,
             health_check_interval_ms: definition.health_check_interval_ms
           ]
         ]},
      restart: :temporary
    }

    DynamicSupervisor.start_child(__MODULE__, child_spec)
  end

  def terminate_session(pid) when is_pid(pid) do
    DynamicSupervisor.terminate_child(__MODULE__, pid)
  end
end
