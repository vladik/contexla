defmodule Contexla.Platform.Connections.Gateway.Sessions do
  @moduledoc """
  Tracks one supervised session process per Connection record.

  For connectors that implement `open_connection/1`, the session process holds the
  opaque state returned by that callback. For stateless connectors, `{:ok, nil}` is
  returned immediately without consulting this registry.

  Failed session opens enter exponential backoff (5 s → 10 s → … capped at 5 min).
  Crashed sessions re-enter backoff automatically and Guard is notified so the
  health API reflects the unavailable state.
  """

  use GenServer
  require Logger

  alias Contexla.Platform.Connections.Gateway
  alias Contexla.Platform.Connections.Gateway.{Guard, Session, SessionSupervisor}

  @max_backoff_ms 300_000

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Returns the opaque connector state for the given connection.

  For stateless connectors: `{:ok, nil}`.
  For stateful connectors: opens a session on first call; returns existing state on
  subsequent calls. Returns `{:error, :session_unavailable}` while in backoff.
  """
  @spec get_or_open(map(), term()) :: {:ok, term()} | {:error, term()}
  def get_or_open(connection, definition) do
    if function_exported?(definition.entry_module, :open_connection, 1) do
      GenServer.call(__MODULE__, {:get_or_open, connection, definition})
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
    Phoenix.PubSub.subscribe(Contexla.PubSub, "connection_sessions")
    {:ok, %{sessions: %{}, monitors: %{}, pid_info: %{}}}
  end

  @impl true
  def handle_call({:get_or_open, connection, definition}, _from, state) do
    case Map.get(state.sessions, connection.id) do
      pid when is_pid(pid) ->
        incoming_fp = cred_fingerprint(connection)

        stale? =
          case Map.get(state.pid_info, pid) do
            {_, _, stored_fp} -> stored_fp != incoming_fp
            _ -> false
          end

        if stale? do
          state = do_close_session(connection.id, state)
          open_new_session(connection, definition, state)
        else
          case (try do
                  {:ok, Session.get_state(pid)}
                catch
                  :exit, _ -> :dead
                end) do
            {:ok, connector_state} ->
              {:reply, {:ok, connector_state}, state}

            :dead ->
              state = %{state | sessions: Map.delete(state.sessions, connection.id)}
              open_new_session(connection, definition, state)
          end
        end

      {:backing_off, _, _, _, _} ->
        {:reply, {:error, :session_unavailable}, state}

      nil ->
        open_new_session(connection, definition, state)
    end
  end

  @impl true
  def handle_cast({:close, connection_id}, state) do
    {:noreply, do_close_session(connection_id, state)}
  end

  @impl true
  def handle_info({:close_session, connection_id}, state) do
    Guard.reset(connection_id)
    {:noreply, do_close_session(connection_id, state)}
  end

  @impl true
  def handle_info({:DOWN, ref, :process, pid, reason}, state) do
    {connection_id, monitors} = Map.pop(state.monitors, ref)
    {conn_def, pid_info} = Map.pop(state.pid_info, pid)
    state = %{state | monitors: monitors, pid_info: pid_info}

    if is_nil(connection_id) do
      {:noreply, state}
    else
      if reason not in [:normal, :shutdown] do
        Logger.warning("Connector session for #{connection_id} crashed: #{inspect(reason)}")
      end

      # Only enter backoff if the sessions map still points to this exact pid
      # (it might have been replaced by a successful retry in between)
      if Map.get(state.sessions, connection_id) == pid and not is_nil(conn_def) do
        {_conn_id, connector_key, _fp} = conn_def
        backoff = backoff_ms(0)

        entry =
          {:backing_off, 0, System.monotonic_time(:millisecond) + backoff, connection_id,
           connector_key}

        sessions = Map.put(state.sessions, connection_id, entry)
        Process.send_after(self(), {:retry_session, connection_id}, backoff)
        Guard.mark_unavailable(connection_id, :session_crashed)
        {:noreply, %{state | sessions: sessions}}
      else
        sessions = Map.delete(state.sessions, connection_id)
        {:noreply, %{state | sessions: sessions}}
      end
    end
  end

  @impl true
  def handle_info({:retry_session, connection_id}, state) do
    case Map.get(state.sessions, connection_id) do
      {:backing_off, attempt, _retry_at, ^connection_id, connector_key} ->
        case Gateway.load_for_session(connection_id) do
          {:ok, connection, definition} ->
            case SessionSupervisor.start_session(connection, definition) do
              {:ok, pid} ->
                ref = Process.monitor(pid)
                sessions = Map.put(state.sessions, connection_id, pid)
                monitors = Map.put(state.monitors, ref, connection_id)

                pid_info =
                  Map.put(
                    state.pid_info,
                    pid,
                    {connection_id, connector_key, cred_fingerprint(connection)}
                  )

                Guard.mark_recovered(connection_id)
                {:noreply, %{state | sessions: sessions, monitors: monitors, pid_info: pid_info}}

              {:error, reason} ->
                new_attempt = attempt + 1
                backoff = backoff_ms(new_attempt)

                Logger.warning(
                  "Session retry failed for #{connection_id} (attempt #{new_attempt}): #{inspect(reason)}"
                )

                entry =
                  {:backing_off, new_attempt, System.monotonic_time(:millisecond) + backoff,
                   connection_id, connector_key}

                sessions = Map.put(state.sessions, connection_id, entry)
                Process.send_after(self(), {:retry_session, connection_id}, backoff)
                {:noreply, %{state | sessions: sessions}}
            end

          {:error, reason} ->
            new_attempt = attempt + 1
            backoff = backoff_ms(new_attempt)

            Logger.warning(
              "Session retry load failed for #{connection_id} (attempt #{new_attempt}): #{inspect(reason)}"
            )

            entry =
              {:backing_off, new_attempt, System.monotonic_time(:millisecond) + backoff,
               connection_id, connector_key}

            sessions = Map.put(state.sessions, connection_id, entry)
            Process.send_after(self(), {:retry_session, connection_id}, backoff)
            {:noreply, %{state | sessions: sessions}}
        end

      _ ->
        {:noreply, state}
    end
  end

  defp do_close_session(connection_id, state) do
    case Map.pop(state.sessions, connection_id) do
      {nil, sessions} ->
        %{state | sessions: sessions}

      {pid, sessions} when is_pid(pid) ->
        SessionSupervisor.terminate_session(pid)
        %{state | sessions: sessions}

      {{:backing_off, _, _, _, _}, sessions} ->
        %{state | sessions: sessions}
    end
  end

  defp open_new_session(connection, definition, state) do
    case SessionSupervisor.start_session(connection, definition) do
      {:ok, pid} ->
        ref = Process.monitor(pid)
        connector_state = Session.get_state(pid)
        sessions = Map.put(state.sessions, connection.id, pid)
        monitors = Map.put(state.monitors, ref, connection.id)

        pid_info =
          Map.put(
            state.pid_info,
            pid,
            {connection.id, connection.connector_key, cred_fingerprint(connection)}
          )

        {:reply, {:ok, connector_state},
         %{state | sessions: sessions, monitors: monitors, pid_info: pid_info}}

      {:error, reason} ->
        Logger.warning("Session open failed for #{connection.id}: #{inspect(reason)}")
        backoff = backoff_ms(0)

        entry =
          {:backing_off, 0, System.monotonic_time(:millisecond) + backoff, connection.id,
           connection.connector_key}

        sessions = Map.put(state.sessions, connection.id, entry)
        Process.send_after(self(), {:retry_session, connection.id}, backoff)
        Guard.mark_unavailable(connection.id, :session_open_failed)
        {:reply, {:error, {:session_unavailable, reason}}, %{state | sessions: sessions}}
    end
  end

  defp cred_fingerprint(connection) do
    :erlang.phash2(connection.credentials)
  end

  defp backoff_ms(attempt) do
    min(trunc(5_000 * :math.pow(2, attempt)), @max_backoff_ms)
  end
end
