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
    case connector_module.open_connection(connection) do
      {:ok, state} ->
        if function_exported?(connector_module, :check_connection, 1) do
          Process.send_after(self(), :check_health, health_check_interval_ms)
        end

        {:ok,
         %{
           connector_module: connector_module,
           connection: connection,
           state: state,
           health_check_interval_ms: health_check_interval_ms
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
  def handle_info(:check_health, data) do
    case data.connector_module.check_connection(data.state) do
      :ok ->
        case verify_credentials(data.connection) do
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
        case verify_credentials(data.connection) do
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

  # Checks that the credentials slot is still valid before attempting a reconnect.
  # :not_found means anonymous (no slot assigned), which is fine.
  # Any other error means the secret was disabled/expired — stop the session.
  defp verify_credentials(%{id: nil}), do: :ok

  defp verify_credentials(connection) do
    case Secrets.resolve_for_use("connection", connection.id, "credentials") do
      {:ok, _, _} -> :ok
      {:error, :not_found} -> :ok
      {:error, reason} -> {:error, reason}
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
