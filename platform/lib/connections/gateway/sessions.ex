defmodule Contexla.Platform.Connections.Gateway.Sessions do
  @moduledoc """
  Tracks one supervised session process per Connection record.

  For connectors that implement `open_connection/1`, the session process holds the
  opaque state returned by that callback. For stateless connectors the registry
  is not consulted — the caller receives `{:ok, nil}` immediately.
  """

  use GenServer
  require Logger

  alias Contexla.Platform.Connections.Gateway.{Session, SessionSupervisor}

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Returns the opaque state for the given connection + connector.

  For stateless connectors (no `open_connection/1`): returns `{:ok, nil}`.
  For stateful connectors: opens a session on first call; returns the existing
  session state on subsequent calls.
  """
  @spec get_or_open(map(), module()) :: {:ok, term()} | {:error, term()}
  def get_or_open(connection, connector_module) do
    if function_exported?(connector_module, :open_connection, 1) do
      GenServer.call(__MODULE__, {:get_or_open, connection, connector_module})
    else
      {:ok, nil}
    end
  end

  @doc "Terminates the session for connection_id, if one is running."
  @spec close(String.t()) :: :ok
  def close(connection_id) do
    GenServer.cast(__MODULE__, {:close, connection_id})
  end

  @impl true
  def init(_opts) do
    {:ok, %{}}
  end

  @impl true
  def handle_call({:get_or_open, connection, connector_module}, _from, sessions) do
    case Map.get(sessions, connection.id) do
      pid when is_pid(pid) and node(pid) == node() ->
        if Process.alive?(pid) do
          {:reply, {:ok, Session.get_state(pid)}, sessions}
        else
          open_new_session(connection, connector_module, sessions)
        end

      _ ->
        open_new_session(connection, connector_module, sessions)
    end
  end

  @impl true
  def handle_cast({:close, connection_id}, sessions) do
    case Map.pop(sessions, connection_id) do
      {nil, sessions} ->
        {:noreply, sessions}

      {pid, sessions} ->
        SessionSupervisor.terminate_session(pid)
        {:noreply, sessions}
    end
  end

  @impl true
  def handle_info({:DOWN, _ref, :process, pid, reason}, sessions) do
    if reason != :normal do
      Logger.warning("Connector session #{inspect(pid)} terminated: #{inspect(reason)}")
    end

    sessions = Map.reject(sessions, fn {_id, p} -> p == pid end)
    {:noreply, sessions}
  end

  defp open_new_session(connection, connector_module, sessions) do
    case SessionSupervisor.start_session(connection, connector_module) do
      {:ok, pid} ->
        Process.monitor(pid)
        state = Session.get_state(pid)
        {:reply, {:ok, state}, Map.put(sessions, connection.id, pid)}

      {:error, reason} ->
        {:reply, {:error, reason}, sessions}
    end
  end
end
