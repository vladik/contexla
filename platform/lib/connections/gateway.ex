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
  alias Contexla.Platform.BundleRegistry

  @doc "Read using the connector declared on the connection. Result includes :connector_key."
  @spec read(params :: map(), connection :: Connection.t()) :: {:ok, map()} | {:error, term()}
  def read(%{resource: _} = params, %Connection{} = connection) do
    t0 = System.monotonic_time(:millisecond)
    result = do_read(normalize_params(params), connection)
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

  defp do_read(%{resource: _} = params, %Connection{} = connection) do
    with {:ok, definition} <- BundleRegistry.fetch_connector(connection.connector_key),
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

  defp normalize_params(params) do
    params
    |> Map.put_new(:ref, nil)
    |> Map.put_new(:options, %{})
  end

  defp extract_error_code({:ok, _}), do: nil
  defp extract_error_code(:ok), do: nil
  defp extract_error_code({:error, reason}) when is_atom(reason), do: Atom.to_string(reason)
  defp extract_error_code({:error, {reason, _}}) when is_atom(reason), do: Atom.to_string(reason)
  defp extract_error_code({:error, _}), do: "error"

  @doc """
  Read all pages from a paginated connector endpoint and accumulate results.

  If the connector implements `fetch_page/3`, loops until `next_cursor == :done`
  or `max_pages` is reached (default 10). If the connector only implements `read/2`,
  delegates to it and wraps the result as a single-page response.

  Records **one** `connection_events` row for the entire operation with
  `metadata: %{"pages" => n}`.

  Returns `%{items: list(), pages: non_neg_integer(), fetched_at: DateTime.t(), truncated: boolean()}`.
  `truncated: true` means max_pages was hit before `:done` was returned.
  """
  @spec read_all(params :: map(), connection :: Connection.t(), opts :: keyword()) ::
          {:ok,
           %{
             items: list(),
             pages: non_neg_integer(),
             fetched_at: DateTime.t(),
             truncated: boolean()
           }}
          | {:error, term()}
  def read_all(%{resource: _} = params, %Connection{} = connection, opts \\ []) do
    max_pages = Keyword.get(opts, :max_pages, 10)
    t0 = System.monotonic_time(:millisecond)
    result = do_read_all(normalize_params(params), connection, max_pages)
    duration_ms = System.monotonic_time(:millisecond) - t0

    pages = case result do
      {:ok, %{pages: n}} -> n
      _ -> 0
    end

    _ =
      ConnectionEvents.record(%{
        connection_id: connection.id,
        connector_key: connection.connector_key,
        event_type: "read",
        outcome: if(match?({:ok, _}, result), do: "ok", else: "error"),
        error_code: extract_error_code(result),
        duration_ms: duration_ms,
        metadata: %{"pages" => pages}
      })

    result
  end

  defp do_read_all(params, connection, max_pages) do
    case BundleRegistry.fetch_connector(connection.connector_key) do
      {:ok, definition} ->
        if function_exported?(definition.entry_module, :fetch_page, 3) do
          with {:ok, connection} <- OAuth.maybe_refresh(connection, definition),
               :ok <- Guard.check_and_acquire(connection.id, definition, connection.settings || %{}) do
            result =
              try do
                with {:ok, state} <- Sessions.get_or_open(connection, definition) do
                  effective_state = if is_nil(state), do: connection, else: state
                  accumulate_pages(definition.entry_module, params, :first, effective_state, [], 0, max_pages)
                end
              rescue
                e -> {:error, {:connector_exception, Exception.message(e)}}
              end

            Guard.release(connection.id, if(match?({:ok, _}, result), do: :ok, else: :error))
            result
          end
        else
          case do_read(params, connection) do
            {:ok, r} ->
              {:ok, %{items: List.wrap(r.data), pages: 1, fetched_at: r.fetched_at, truncated: false}}

            error ->
              error
          end
        end

      {:error, :not_found} ->
        {:error, {:unknown_connector, connection.connector_key}}
    end
  end

  defp accumulate_pages(_mod, _params, _cursor, _state, acc, page_count, max_pages)
       when page_count >= max_pages do
    items = acc |> Enum.reverse() |> List.flatten()
    {:ok, %{items: items, pages: page_count, fetched_at: DateTime.utc_now(:second), truncated: true}}
  end

  defp accumulate_pages(mod, params, cursor, state, acc, page_count, max_pages) do
    case mod.fetch_page(params, cursor, state) do
      {:ok, %{items: items, next_cursor: :done}} ->
        all = [items | acc] |> Enum.reverse() |> List.flatten()
        {:ok, %{items: all, pages: page_count + 1, fetched_at: DateTime.utc_now(:second), truncated: false}}

      {:ok, %{items: items, next_cursor: next_cursor}} ->
        accumulate_pages(mod, params, next_cursor, state, [items | acc], page_count + 1, max_pages)

      {:error, _} = error ->
        error
    end
  end

  @doc "Write data using the connector declared on the connection. Result includes :connector_key."
  @spec write(params :: map(), connection :: Connection.t()) :: {:ok, map()} | {:error, term()}
  def write(%{resource: _, method: _} = params, %Connection{} = connection) do
    t0 = System.monotonic_time(:millisecond)
    result = do_write(normalize_params(params), connection)
    duration_ms = System.monotonic_time(:millisecond) - t0

    _ =
      ConnectionEvents.record(%{
        connection_id: connection.id,
        connector_key: connection.connector_key,
        event_type: "write",
        outcome: if(match?({:ok, _}, result), do: "ok", else: "error"),
        error_code: extract_error_code(result),
        duration_ms: duration_ms,
        metadata: %{}
      })

    result
  end

  defp do_write(%{resource: _, method: _} = params, %Connection{} = connection) do
    with {:ok, definition} <- BundleRegistry.fetch_connector(connection.connector_key),
         {:ok, connection} <- OAuth.maybe_refresh(connection, definition),
         :ok <- Guard.check_and_acquire(connection.id, definition, connection.settings || %{}) do
      result =
        try do
          with {:ok, state} <- Sessions.get_or_open(connection, definition) do
            effective_state = if is_nil(state), do: connection, else: state
            definition.entry_module.write(params, effective_state)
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

  @doc """
  Validate and record an inbound webhook request for the given connection.

  Calls the connector's `validate_webhook/2` with the raw request map
  (`%{headers: list, body: binary, params: map}`). Returns `:ok` on successful
  validation or `{:error, reason}` if the connector rejects the request.
  Always records one `connection_events` row regardless of outcome.
  """
  @spec receive_webhook(request :: map(), connection :: Connection.t()) ::
          :ok | {:error, term()}
  def receive_webhook(request, %Connection{} = connection) do
    t0 = System.monotonic_time(:millisecond)
    result = do_receive_webhook(request, connection)
    duration_ms = System.monotonic_time(:millisecond) - t0

    _ =
      ConnectionEvents.record(%{
        connection_id: connection.id,
        connector_key: connection.connector_key,
        event_type: "webhook_received",
        outcome: if(result == :ok, do: "ok", else: "error"),
        error_code: extract_error_code(result),
        duration_ms: duration_ms,
        metadata: %{}
      })

    result
  end

  defp do_receive_webhook(request, %Connection{} = connection) do
    case BundleRegistry.fetch_connector(connection.connector_key) do
      {:ok, definition} ->
        if function_exported?(definition.entry_module, :validate_webhook, 2) do
          try do
            definition.entry_module.validate_webhook(connection, request)
          rescue
            e -> {:error, {:connector_exception, Exception.message(e)}}
          end
        else
          {:error, :not_supported}
        end

      {:error, :not_found} ->
        {:error, {:unknown_connector, connection.connector_key}}
    end
  end


  @doc "Tests connectivity for a connection without opening a persistent session."
  @spec test_connection(Connection.t()) :: :ok | {:error, term()}
  def test_connection(%Connection{} = connection) do
    case BundleRegistry.fetch_connector(connection.connector_key) do
      {:ok, definition} ->
        with {:ok, connection} <- OAuth.maybe_refresh(connection, definition) do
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
        end

      {:error, :not_found} ->
        {:error, {:unknown_connector, connection.connector_key}}
    end
  end

  @doc "Returns the connector definition for a given key."
  @spec connector_definition(String.t()) :: {:ok, map()} | {:error, :not_found}
  def connector_definition(connector_key), do: BundleRegistry.fetch_connector(connector_key)

  @doc "Returns available connectors as [{connector_key, label}] for use in UI selectors."
  @spec available_connectors() :: [{String.t(), String.t()}]
  def available_connectors do
    BundleRegistry.connectors()
    |> Enum.map(fn definition -> {definition.connector_key, definition.name} end)
    |> Enum.sort_by(&elem(&1, 1))
  end

  @doc "Returns the settings field specs for a given connector key."
  @spec settings_fields(String.t()) :: [map()]
  def settings_fields(connector_key) do
    case BundleRegistry.fetch_connector(connector_key) do
      {:ok, definition} -> definition.entry_module.settings_fields()
      {:error, :not_found} -> []
    end
  end

  @doc "Returns the manifest capacity defaults for a connector key."
  @spec connector_manifest_defaults(String.t()) :: map()
  def connector_manifest_defaults(connector_key) do
    case BundleRegistry.fetch_connector(connector_key) do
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

  - `{:healthy, %{}}` — circuit closed, no active backoff
  - `{:degraded, map()}` — recent failures but circuit not yet open
  - `{:unavailable, reason}` — circuit open or session in backoff
  """
  @spec connection_health(String.t()) ::
          {:healthy, map()} | {:degraded, map()} | {:unavailable, atom()}
  def connection_health(connection_id), do: Guard.health(connection_id)
end
