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
  alias Contexla.Platform.Connections.ConnectionStore
  alias Contexla.Platform.Connections.Events, as: ConnectionEvents
  alias Contexla.Platform.Connections.OAuth
  alias Contexla.Platform.Connections.Gateway.{Guard, Sessions}
  alias Contexla.Platform.BundleRegistry
  alias Contexla.Platform.Secrets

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
    with {:ok, connection} <- with_credentials(connection),
         {:ok, definition} <- BundleRegistry.fetch_connector(connection.connector_key),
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

  # Populates connection.credentials from Secrets before dispatch.
  # Fail-closed on the credentials slot: :not_found = anonymous (OK); any other
  # error (disabled, expired) = reject the dispatch, never fall back to anonymous.
  # Supplementary oauth_client and oauth_tokens slots use the same policy.
  # Connections without an id (unsaved, used in test_connection for :new) pass through unchanged.
  defp with_credentials(%Connection{id: nil} = connection), do: {:ok, connection}

  defp with_credentials(%Connection{} = connection) do
    with {:ok, static} <- resolve_slot(connection.id, "credentials"),
         {:ok, with_client} <- merge_slot(connection.id, "oauth_client", static),
         {:ok, full} <- merge_slot(connection.id, "oauth_tokens", with_client) do
      {:ok, %{connection | credentials: full}}
    end
  end

  defp resolve_slot(connection_id, slot) do
    case Secrets.resolve_for_use("connection", connection_id, slot) do
      {:ok, payload, _} -> {:ok, payload}
      {:error, :not_found} -> {:ok, %{}}
      {:error, reason} -> {:error, {:credential_resolution_failed, reason}}
    end
  end

  defp merge_slot(connection_id, slot, base) do
    case Secrets.resolve_for_use("connection", connection_id, slot) do
      {:ok, payload, _} -> {:ok, Map.merge(base, payload)}
      {:error, :not_found} -> {:ok, base}
      {:error, reason} -> {:error, {:credential_resolution_failed, reason}}
    end
  end

  # Fail-closed credential resolution for inbound webhooks.
  # :not_found → no credentials slot configured → pass through (anonymous webhook).
  # Any other error → credentials exist but are invalid/disabled/expired → reject.
  defp resolve_webhook_credentials(%Connection{} = connection) do
    case Secrets.resolve_for_use("connection", connection.id, "credentials") do
      {:ok, payload, _} ->
        {:ok, %{connection | credentials: payload}}

      {:error, :not_found} ->
        {:ok, connection}

      {:error, reason} ->
        {:error, {:credential_resolution_failed, reason}}
    end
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

    pages =
      case result do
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
    case with_credentials(connection) do
      {:error, _} = err ->
        err

      {:ok, connection} ->
        case BundleRegistry.fetch_connector(connection.connector_key) do
          {:ok, definition} ->
            if function_exported?(definition.entry_module, :fetch_page, 3) do
              with {:ok, connection} <- OAuth.maybe_refresh(connection, definition),
                   :ok <-
                     Guard.check_and_acquire(
                       connection.id,
                       definition,
                       connection.settings || %{}
                     ) do
                result =
                  try do
                    with {:ok, state} <- Sessions.get_or_open(connection, definition) do
                      effective_state = if is_nil(state), do: connection, else: state

                      accumulate_pages(
                        definition.entry_module,
                        params,
                        :first,
                        effective_state,
                        [],
                        0,
                        max_pages
                      )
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
                  {:ok,
                   %{
                     items: List.wrap(r.data),
                     pages: 1,
                     fetched_at: r.fetched_at,
                     truncated: false
                   }}

                error ->
                  error
              end
            end

          {:error, :not_found} ->
            {:error, {:unknown_connector, connection.connector_key}}
        end
    end
  end

  defp accumulate_pages(_mod, _params, _cursor, _state, acc, page_count, max_pages)
       when page_count >= max_pages do
    items = acc |> Enum.reverse() |> List.flatten()

    {:ok,
     %{items: items, pages: page_count, fetched_at: DateTime.utc_now(:second), truncated: true}}
  end

  defp accumulate_pages(mod, params, cursor, state, acc, page_count, max_pages) do
    case mod.fetch_page(params, cursor, state) do
      {:ok, %{items: items, next_cursor: :done}} ->
        all = [items | acc] |> Enum.reverse() |> List.flatten()

        {:ok,
         %{
           items: all,
           pages: page_count + 1,
           fetched_at: DateTime.utc_now(:second),
           truncated: false
         }}

      {:ok, %{items: items, next_cursor: next_cursor}} ->
        accumulate_pages(
          mod,
          params,
          next_cursor,
          state,
          [items | acc],
          page_count + 1,
          max_pages
        )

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
    with {:ok, connection} <- with_credentials(connection),
         {:ok, definition} <- BundleRegistry.fetch_connector(connection.connector_key),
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
    case resolve_webhook_credentials(connection) do
      {:ok, connection} ->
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

      {:error, _} = err ->
        err
    end
  end

  @doc "Tests connectivity for a connection without opening a persistent session."
  @spec test_connection(Connection.t()) :: :ok | {:error, term()}
  def test_connection(%Connection{} = connection) do
    with {:ok, connection} <- with_credentials(connection) do
      case BundleRegistry.fetch_connector(connection.connector_key) do
        {:ok, definition} ->
          with {:ok, connection} <- OAuth.maybe_refresh(connection, definition) do
            mod = definition.entry_module

            cond do
              function_exported?(mod, :test_connection, 1) ->
                mod.test_connection(connection)

              function_exported?(mod, :open_connection, 1) ->
                with {:ok, state} <- mod.open_connection(connection) do
                  if function_exported?(mod, :close_connection, 1),
                    do: mod.close_connection(state)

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
  end

  @doc """
  Loads a Connection with freshly resolved credentials and its connector definition.

  Used by Sessions.handle_info({:retry_session, ...}) so that session retries
  always use current credential values rather than the stale struct that was
  stored when the session originally opened or failed.
  """
  @spec load_for_session(String.t()) ::
          {:ok, Connection.t(), map()} | {:error, term()}
  def load_for_session(connection_id) do
    with {:ok, connection} <-
           (case ConnectionStore.get(connection_id) do
              nil -> {:error, :connection_not_found}
              c -> {:ok, c}
            end),
         {:ok, connection} <- with_credentials(connection),
         {:ok, definition} <- BundleRegistry.fetch_connector(connection.connector_key) do
      {:ok, connection, definition}
    else
      {:error, :not_found} -> {:error, {:unknown_connector, nil}}
      error -> error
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
