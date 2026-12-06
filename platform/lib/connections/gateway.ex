defmodule Contexla.Platform.Connections.Gateway do
  @moduledoc """
  Dispatches read/write requests to the correct connector for a given Connection record.

  For stateful connectors (those implementing `open_connection/1`), a supervised session
  process is reused across requests. For stateless connectors the connection record itself
  is passed as state so credentials remain accessible to the connector.

  Every read is gated through `Guard`, which enforces the circuit breaker, rate limit,
  and concurrency limit declared in the connector manifest (overridable per connection).
  """

  alias Contexla.Platform.Connections.Connection
  alias Contexla.Platform.Connections.Events, as: ConnectionEvents
  alias Contexla.Platform.Connections.OAuth
  alias Contexla.Platform.Connections.Gateway.{Guard, Sessions}
  alias Contexla.Platform.Packages.Registry

  @doc "Read using the connector declared on the connection. Result includes :connector_key."
  @spec read(params :: map(), connection :: Connection.t()) :: {:ok, map()} | {:error, term()}
  def read(%{endpoint: _} = params, %Connection{} = connection) do
    t0 = System.monotonic_time(:millisecond)
    result = do_read(params, connection)
    duration_ms = System.monotonic_time(:millisecond) - t0

    _ =
      ConnectionEvents.record(%{
        connection_id: connection.id,
        connector_key: connection.connector_key,
        event_type: "read",
        outcome: if(match?({:ok, _}, result), do: "ok", else: "error"),
        error_code: extract_error_code(result),
        duration_ms: duration_ms,
        metadata: %{}
      })

    result
  end

  defp do_read(%{endpoint: _} = params, %Connection{} = connection) do
    with {:ok, definition} <- Registry.fetch_connector(connection.connector_key),
         {:ok, connection} <- OAuth.maybe_refresh(connection, definition),
         :ok <- Guard.check_and_acquire(connection.id, definition, connection.settings || %{}) do
      result =
        try do
          with {:ok, state} <- Sessions.get_or_open(connection, definition) do
            effective_state = if is_nil(state), do: connection, else: state
            definition.entry_module.read(params, effective_state)
          end
        rescue
          e -> {:error, {:connector_exception, Exception.message(e)}}
        end

      Guard.release(connection.id, if(match?({:ok, _}, result), do: :ok, else: :error))

      case result do
        {:ok, r} -> {:ok, Map.put(r, :connector_key, connection.connector_key)}
        error -> error
      end
    else
      {:error, :not_found} -> {:error, {:unknown_connector, connection.connector_key}}
      error -> error
    end
  end

  defp extract_error_code({:ok, _}), do: nil
  defp extract_error_code({:error, reason}) when is_atom(reason), do: Atom.to_string(reason)
  defp extract_error_code({:error, {reason, _}}) when is_atom(reason), do: Atom.to_string(reason)
  defp extract_error_code({:error, _}), do: "error"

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

  @doc "Returns the connector definition for a given key."
  @spec connector_definition(String.t()) :: {:ok, map()} | {:error, :not_found}
  def connector_definition(connector_key), do: Registry.fetch_connector(connector_key)

  @doc "Returns available connectors as [{connector_key, label}] for use in UI selectors."
  @spec available_connectors() :: [{String.t(), String.t()}]
  def available_connectors do
    Registry.connectors()
    |> Enum.map(fn definition -> {definition.connector_key, definition.name} end)
    |> Enum.sort_by(&elem(&1, 1))
  end

  @doc "Returns the settings field specs for a given connector key."
  @spec settings_fields(String.t()) :: [map()]
  def settings_fields(connector_key) do
    case Registry.fetch_connector(connector_key) do
      {:ok, definition} -> definition.entry_module.settings_fields()
      {:error, :not_found} -> []
    end
  end

  @doc "Returns the manifest capacity defaults for a connector key."
  @spec connector_manifest_defaults(String.t()) :: map()
  def connector_manifest_defaults(connector_key) do
    case Registry.fetch_connector(connector_key) do
      {:ok, definition} ->
        %{
          failure_threshold: definition.failure_threshold,
          max_concurrency: definition.max_concurrency,
          rate_limit_per_minute: definition.rate_limit_per_minute,
          health_check_interval_ms: definition.health_check_interval_ms
        }

      {:error, :not_found} ->
        %{}
    end
  end

  @doc """
  Returns the current health status for a connection.

  - `{:healthy, nil}` — circuit closed, no active backoff
  - `{:degraded, map()}` — recent failures but circuit not yet open
  - `{:unavailable, reason}` — circuit open or session in backoff
  """
  @spec connection_health(String.t()) ::
          {:healthy, nil} | {:degraded, map()} | {:unavailable, atom()}
  def connection_health(connection_id), do: Guard.health(connection_id)
end
