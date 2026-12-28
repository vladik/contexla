defmodule Contexla.Platform.Connections.Gateway.Session do
  @moduledoc """
  GenServer holding the opaque connector state for one Connection.

  Opened by calling `connector_module.open_connection/1`. Runs periodic
  health checks if the connector exports `check_connection/1`, attempting
  an inline reconnect on failure before stopping. Calls
  `connector_module.close_connection/1` on terminate if exported.
  """

  use GenServer
  require Logger

  alias Contexla.Platform.Secrets

  def start_link(opts) do
    connection = Keyword.fetch!(opts, :connection)
    connector_module = Keyword.fetch!(opts, :connector_module)
    health_check_interval_ms = Keyword.get(opts, :health_check_interval_ms, 60_000)
    GenServer.start_link(__MODULE__, {connection, connector_module, health_check_interval_ms})
  end

  def get_state(pid), do: GenServer.call(pid, :get_state)

  @impl true
  def init({connection, connector_module, health_check_interval_ms}) do
    # Subscribe before opening so credential-rotation broadcasts sent between
    # process start and entering the message loop are queued rather than lost.
    Phoenix.PubSub.subscribe(Contexla.PubSub, "connection_sessions")

    case connector_module.open_connection(connection) do
      {:ok, state} ->
        # Atomic snapshot: reads secret_id and version in one transaction so the
        # pair always refers to the same Secret row.
        {open_secret_id, open_version} = snapshot_credentials_identity(connection)

        if function_exported?(connector_module, :check_connection, 1) do
          Process.send_after(self(), :check_health, health_check_interval_ms)
        end

        {:ok,
         %{
           connector_module: connector_module,
           connection: connection,
           state: state,
           health_check_interval_ms: health_check_interval_ms,
           cred_secret_id: open_secret_id,
           cred_version: open_version
         }}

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
  def handle_info({:close_session, connection_id}, %{connection: %{id: connection_id}} = data) do
    Logger.info("Session #{connection_id} received close_session broadcast, stopping")
    {:stop, :close_session_broadcast, data}
  end

  def handle_info({:close_session, _other_id}, data), do: {:noreply, data}

  @impl true
  def handle_info(:check_health, data) do
    case data.connector_module.check_connection(data.state) do
      :ok ->
        case verify_credentials(data.connection, data.cred_secret_id, data.cred_version) do
          :ok ->
            Process.send_after(self(), :check_health, data.health_check_interval_ms)
            {:noreply, data}

          {:error, cred_reason} ->
            Logger.warning(
              "Credentials revoked for #{data.connection.id} (#{inspect(cred_reason)}), stopping session"
            )

            {:stop, {:credentials_revoked, cred_reason}, data}
        end

      {:error, reason} ->
        Logger.warning(
          "Health check failed for #{data.connection.id} (#{inspect(reason)}), attempting reconnect"
        )

        # Verify credentials are still valid before reconnecting — revoked or
        # disabled credentials should stop the session, not silently reconnect.
        case verify_credentials(data.connection, data.cred_secret_id, data.cred_version) do
          :ok ->
            case data.connector_module.open_connection(data.connection) do
              {:ok, new_state} ->
                Process.send_after(self(), :check_health, data.health_check_interval_ms)
                {:noreply, %{data | state: new_state}}

              {:error, reconnect_reason} ->
                Logger.warning(
                  "Reconnect failed for #{data.connection.id}: #{inspect(reconnect_reason)}"
                )

                {:stop, :health_check_reconnect_failed, data}
            end

          {:error, cred_reason} ->
            Logger.warning(
              "Credentials revoked for #{data.connection.id} (#{inspect(cred_reason)}), stopping session"
            )

            {:stop, {:credentials_revoked, cred_reason}, data}
        end
    end
  end

  # Atomically snapshots the credentials identity (secret_id + version) at
  # session-open time so health checks can detect rotation or reassignment.
  defp snapshot_credentials_identity(%{id: nil}), do: {nil, nil}

  defp snapshot_credentials_identity(connection) do
    case Secrets.resolve_slot_with_identity("connection", connection.id, "credentials") do
      {:ok, _payload, version, secret_id} -> {secret_id, version}
      _ -> {nil, nil}
    end
  end

  # Checks that the credentials slot is still valid and unchanged from open time.
  # Uses resolve_slot_with_identity so secret_id and version are verified atomically.
  # :not_found is allowed only when the session was opened without credentials.
  defp verify_credentials(%{id: nil}, _secret_id, _version), do: :ok

  defp verify_credentials(connection, expected_secret_id, expected_version) do
    case Secrets.resolve_slot_with_identity("connection", connection.id, "credentials") do
      {:ok, _payload, ^expected_version, ^expected_secret_id} ->
        :ok

      {:ok, _payload, _version, ^expected_secret_id} ->
        {:error, :credentials_rotated}

      {:ok, _payload, _version, _different_id} ->
        {:error, :credentials_identity_changed}

      {:error, :not_found} when is_nil(expected_secret_id) ->
        :ok

      {:error, :not_found} ->
        {:error, :credentials_removed}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @impl true
  def terminate(_reason, %{connector_module: connector_module, state: state}) do
    if function_exported?(connector_module, :close_connection, 1) do
      connector_module.close_connection(state)
    end

    :ok
  end
end
