defmodule Contexla.Platform.Connections.Gateway.Guard do
  @moduledoc """
  Protection layer for connection reads: circuit breaker, rate limiter, and concurrency limiter.

  One ETS row per active connection. All mutations go through this GenServer for atomicity.
  `health/1` reads ETS directly for low-latency access from any process.

  Config priority: connection.settings > manifest definition > platform defaults.
  """

  use GenServer

  @table :connection_guards
  @cooldown_ms 30_000
  @rate_window_ms 60_000

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Checks circuit, rate limit, and concurrency for the given connection. Acquires a slot.

  Returns `:ok` or `{:error, :circuit_open | :rate_limited | :at_capacity}`.
  Automatically releases the slot if the calling process crashes before `release/2`.
  """
  @spec check_and_acquire(String.t(), term(), map()) :: :ok | {:error, atom()}
  def check_and_acquire(connection_id, definition, settings \\ %{}) do
    GenServer.call(__MODULE__, {:check_and_acquire, connection_id, definition, settings, self()})
  end

  @doc "Must be called after every read, success or failure. Updates circuit breaker state."
  @spec release(String.t(), :ok | :error) :: :ok
  def release(connection_id, result) do
    GenServer.cast(__MODULE__, {:release, connection_id, result})
  end

  @doc "Clears all guard state for a connection. Called on connection update/delete."
  @spec reset(String.t()) :: :ok
  def reset(connection_id) do
    GenServer.call(__MODULE__, {:reset, connection_id})
  end

  @doc "Called by Sessions when a session enters backoff."
  @spec mark_unavailable(String.t(), atom()) :: :ok
  def mark_unavailable(connection_id, reason) do
    GenServer.cast(__MODULE__, {:mark_unavailable, connection_id, reason})
  end

  @doc "Called by Sessions when a session recovers from backoff."
  @spec mark_recovered(String.t()) :: :ok
  def mark_recovered(connection_id) do
    GenServer.cast(__MODULE__, {:mark_recovered, connection_id})
  end

  @doc "Returns the current health status for a connection. Reads ETS directly."
  @spec health(String.t()) ::
          {:healthy, nil} | {:degraded, map()} | {:unavailable, atom()}
  def health(connection_id) do
    case :ets.lookup(@table, connection_id) do
      [] ->
        {:healthy, nil}

      [{_, %{circuit: :open}}] ->
        {:unavailable, :circuit_open}

      [{_, %{circuit: :half_open}}] ->
        {:degraded, %{reason: :probing}}

      [{_, %{backoff_reason: reason}}] when not is_nil(reason) ->
        {:unavailable, reason}

      [{_, %{failure_count: 0}}] ->
        {:healthy, nil}

      [{_, %{failure_count: n, failure_threshold: threshold}}] when n > 0 ->
        {:degraded, %{failure_count: n, failure_threshold: threshold}}

      _ ->
        {:healthy, nil}
    end
  end

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :protected, :set, {:read_concurrency, true}])
    {:ok, %{monitors: %{}}}
  end

  @impl true
  def handle_call({:check_and_acquire, connection_id, definition, settings, caller_pid}, _from, state) do
    config = resolve_config(definition, settings)
    now_ms = System.monotonic_time(:millisecond)
    row = ensure_row_with_threshold(connection_id, config.failure_threshold, now_ms)

    with :ok <- check_circuit(row, now_ms),
         :ok <- check_rate(row, config, now_ms),
         :ok <- check_slots(row, config) do
      updated =
        row
        |> maybe_transition_to_half_open(now_ms)
        |> maybe_reset_rate_window(now_ms)
        |> Map.update!(:rate_count, &(&1 + 1))
        |> Map.update!(:slot_count, &(&1 + 1))

      :ets.insert(@table, {connection_id, updated})

      ref = Process.monitor(caller_pid)
      {:reply, :ok, %{state | monitors: Map.put(state.monitors, ref, connection_id)}}
    else
      {:error, reason} ->
        :telemetry.execute(
          [:contexla, :connection, :guard_rejected],
          %{count: 1},
          %{connection_id: connection_id, reason: reason}
        )

        {:reply, {:error, reason}, state}
    end
  end

  def handle_call({:reset, connection_id}, _from, state) do
    :ets.delete(@table, connection_id)
    {:reply, :ok, state}
  end

  @impl true
  def handle_cast({:release, connection_id, result}, state) do
    case :ets.lookup(@table, connection_id) do
      [{_, row}] ->
        updated = apply_release(row, result, connection_id)
        :ets.insert(@table, {connection_id, updated})

      [] ->
        :ok
    end

    {:noreply, state}
  end

  def handle_cast({:mark_unavailable, connection_id, reason}, state) do
    now_ms = System.monotonic_time(:millisecond)
    row = ensure_row(connection_id, now_ms)
    :ets.insert(@table, {connection_id, %{row | backoff_reason: reason}})
    {:noreply, state}
  end

  def handle_cast({:mark_recovered, connection_id}, state) do
    case :ets.lookup(@table, connection_id) do
      [{_, row}] -> :ets.insert(@table, {connection_id, %{row | backoff_reason: nil}})
      [] -> :ok
    end

    {:noreply, state}
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    case Map.pop(state.monitors, ref) do
      {nil, monitors} ->
        {:noreply, %{state | monitors: monitors}}

      {connection_id, monitors} ->
        # Caller crashed without calling release — free the slot
        case :ets.lookup(@table, connection_id) do
          [{_, row}] ->
            :ets.insert(@table, {connection_id, %{row | slot_count: max(0, row.slot_count - 1)}})

          [] ->
            :ok
        end

        {:noreply, %{state | monitors: monitors}}
    end
  end

  defp apply_release(row, :ok, connection_id) do
    new_row = %{row | slot_count: max(0, row.slot_count - 1)}

    case row.circuit do
      :half_open ->
        :telemetry.execute([:contexla, :connection, :circuit_closed], %{}, %{
          connection_id: connection_id
        })

        %{new_row | circuit: :closed, failure_count: 0}

      _ ->
        %{new_row | failure_count: 0}
    end
  end

  defp apply_release(row, :error, connection_id) do
    new_row = %{row | slot_count: max(0, row.slot_count - 1)}
    new_failures = row.failure_count + 1

    case row.circuit do
      :half_open ->
        # Probe failed — reopen circuit
        :telemetry.execute([:contexla, :connection, :circuit_opened], %{}, %{
          connection_id: connection_id
        })

        %{new_row | circuit: :open, failure_count: new_failures, last_failure_ms: now_ms()}

      :open ->
        %{new_row | failure_count: new_failures, last_failure_ms: now_ms()}

      :closed ->
        if new_failures >= row.failure_threshold do
          :telemetry.execute([:contexla, :connection, :circuit_opened], %{}, %{
            connection_id: connection_id
          })

          %{new_row | circuit: :open, failure_count: new_failures, last_failure_ms: now_ms()}
        else
          %{new_row | failure_count: new_failures, last_failure_ms: now_ms()}
        end
    end
  end

  defp check_circuit(%{circuit: :closed}, _now_ms), do: :ok
  defp check_circuit(%{circuit: :half_open}, _now_ms), do: :ok

  defp check_circuit(%{circuit: :open, last_failure_ms: last_ms}, now_ms) do
    if now_ms - last_ms >= @cooldown_ms, do: :ok, else: {:error, :circuit_open}
  end

  defp check_rate(%{rate_count: count, rate_window_ms: window_start}, config, now_ms) do
    case config.rate_limit_per_minute do
      nil ->
        :ok

      limit ->
        effective_count = if now_ms - window_start >= @rate_window_ms, do: 0, else: count
        if effective_count >= limit, do: {:error, :rate_limited}, else: :ok
    end
  end

  defp check_slots(%{slot_count: count}, config) do
    case config.max_concurrency do
      nil -> :ok
      max -> if count >= max, do: {:error, :at_capacity}, else: :ok
    end
  end

  defp maybe_transition_to_half_open(%{circuit: :open} = row, now_ms) do
    if now_ms - row.last_failure_ms >= @cooldown_ms do
      %{row | circuit: :half_open}
    else
      row
    end
  end

  defp maybe_transition_to_half_open(row, _now_ms), do: row

  defp maybe_reset_rate_window(%{rate_window_ms: window_start} = row, now_ms) do
    if now_ms - window_start >= @rate_window_ms do
      %{row | rate_count: 0, rate_window_ms: now_ms}
    else
      row
    end
  end

  defp ensure_row(connection_id, now_ms) do
    case :ets.lookup(@table, connection_id) do
      [{_, row}] ->
        row

      [] ->
        row = %{
          circuit: :closed,
          failure_count: 0,
          last_failure_ms: 0,
          rate_count: 0,
          rate_window_ms: now_ms,
          slot_count: 0,
          backoff_reason: nil,
          failure_threshold: 5
        }

        :ets.insert(@table, {connection_id, row})
        row
    end
  end

  defp ensure_row_with_threshold(connection_id, failure_threshold, now_ms) do
    row = ensure_row(connection_id, now_ms)

    if row.failure_threshold != failure_threshold do
      updated = %{row | failure_threshold: failure_threshold}
      :ets.insert(@table, {connection_id, updated})
      updated
    else
      row
    end
  end

  defp resolve_config(definition, settings) do
    %{
      failure_threshold: to_int(settings["failure_threshold"]) || definition.failure_threshold || 5,
      max_concurrency: to_int(settings["max_concurrency"]) || definition.max_concurrency,
      rate_limit_per_minute:
        to_int(settings["rate_limit_per_minute"]) || definition.rate_limit_per_minute
    }
  end

  defp to_int(nil), do: nil
  defp to_int(v) when is_integer(v), do: v

  defp to_int(v) when is_binary(v) do
    case Integer.parse(v) do
      {n, ""} -> n
      _ -> nil
    end
  end

  defp now_ms, do: System.monotonic_time(:millisecond)
end
