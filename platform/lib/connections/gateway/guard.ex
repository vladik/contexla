defmodule Contexla.Platform.Connections.Gateway.Guard do
  @moduledoc """
  Runtime protection layer for all connector reads.

  Three independently configurable mechanisms per connection:

  - **Circuit breaker** — opens after N consecutive failures (default 5),
    enters a 30-second cooldown, then half-opens to probe. Requests are
    fast-failed while the circuit is open.
  - **Rate limiter** — fixed 60-second window keyed per connection. Rejects
    requests beyond `rate_limit_per_minute`.
  - **Concurrency limiter** — slot counter; rejects new requests at
    `max_concurrency`. Slots are released by the caller or reclaimed
    automatically when the caller process crashes.

  Also receives `mark_unavailable/2` and `mark_recovered/1` signals from
  `Sessions` so the `health/1` read path reflects session-level problems
  without requiring a GenServer round-trip.

  Config priority: connection.settings > connector manifest > built-in defaults.

  Telemetry events emitted (measurements `%{}`, metadata `%{connection_id: id}`):
  - `[:contexla, :connection, :circuit_open]`
  - `[:contexla, :connection, :circuit_close]`
  - `[:contexla, :connection, :rate_limited]`
  - `[:contexla, :connection, :at_capacity]`
  """

  use GenServer
  require Logger

  alias Contexla.Platform.Telemetry.Emitter

  @table :connection_guards
  @circuit_cooldown_s 30
  @default_failure_threshold 5

  # ── ETS row helpers ────────────────────────────────────────────────────────
  #
  # Tuple layout (9 elements):
  #   {id, circuit, failure_count, last_failure_at,
  #    rate_count, rate_window_start, slot_count, session_ok, failure_threshold}

  defp new_row(id) do
    %{
      id: id,
      circuit: :closed,
      failure_count: 0,
      last_failure_at: 0,
      rate_count: 0,
      rate_window_start: 0,
      slot_count: 0,
      session_ok: true,
      failure_threshold: @default_failure_threshold
    }
  end

  defp get_row(id) do
    case :ets.lookup(@table, id) do
      [{_, c, fc, lfa, rc, rws, sc, so, ft}] ->
        %{
          id: id,
          circuit: c,
          failure_count: fc,
          last_failure_at: lfa,
          rate_count: rc,
          rate_window_start: rws,
          slot_count: sc,
          session_ok: so,
          failure_threshold: ft
        }

      [] ->
        new_row(id)
    end
  end

  defp put_row(r) do
    :ets.insert(
      @table,
      {r.id, r.circuit, r.failure_count, r.last_failure_at, r.rate_count,
       r.rate_window_start, r.slot_count, r.session_ok, r.failure_threshold}
    )
  end

  # ── API ────────────────────────────────────────────────────────────────────

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Gates a read request. Returns `:ok` or `{:error, reason}`.

  Reasons: `:circuit_open`, `:rate_limited`, `:at_capacity`.

  Monitors the caller — if the caller crashes without calling `release/2`,
  the concurrency slot is reclaimed and the circuit registers a failure.
  """
  @spec check_and_acquire(String.t(), map(), map()) :: :ok | {:error, atom()}
  def check_and_acquire(connection_id, definition, settings) do
    GenServer.call(__MODULE__, {:check_and_acquire, connection_id, definition, settings, self()})
  end

  @doc "Records the outcome of a read; updates circuit state and releases concurrency slot."
  @spec release(String.t(), :ok | :error) :: :ok
  def release(connection_id, outcome) do
    GenServer.cast(__MODULE__, {:release, connection_id, outcome, self()})
  end

  @doc "Clears all guard state for a connection. Called on connection update/delete."
  @spec reset(String.t()) :: :ok
  def reset(connection_id) do
    GenServer.cast(__MODULE__, {:reset, connection_id})
  end

  @doc """
  Returns the current health of a connection. Reads directly from ETS — no
  GenServer round-trip.

  - `{:healthy, nil}` — circuit closed, no session issues
  - `{:degraded, map()}` — recent failures below threshold, or half-open probe
  - `{:unavailable, reason}` — circuit open or session in exponential backoff
  """
  @spec health(String.t()) :: {:healthy, nil} | {:degraded, map()} | {:unavailable, atom()}
  def health(connection_id) do
    case :ets.lookup(@table, connection_id) do
      [] ->
        {:healthy, nil}

      [{_, :open, _, _, _, _, _, _, _}] ->
        {:unavailable, :circuit_open}

      [{_, _, _, _, _, _, _, false, _}] ->
        {:unavailable, :session_backoff}

      [{_, :half_open, _, _, _, _, _, _, _}] ->
        {:degraded, %{reason: :probing}}

      [{_, :closed, fc, _, _, _, _, _, _}] when fc > 0 ->
        {:degraded, %{failure_count: fc}}

      _ ->
        {:healthy, nil}
    end
  end

  @doc "Called by Sessions when a connection's session enters backoff."
  @spec mark_unavailable(String.t(), atom()) :: :ok
  def mark_unavailable(connection_id, _reason) do
    GenServer.cast(__MODULE__, {:set_session_ok, connection_id, false})
  end

  @doc "Called by Sessions when a connection's session recovers from backoff."
  @spec mark_recovered(String.t()) :: :ok
  def mark_recovered(connection_id) do
    GenServer.cast(__MODULE__, {:set_session_ok, connection_id, true})
  end

  # ── GenServer init ─────────────────────────────────────────────────────────

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :set, :public, {:read_concurrency, true}])
    # ref_pids: %{monitor_ref => {caller_pid, connection_id}}
    {:ok, %{ref_pids: %{}}}
  end

  # ── Calls ──────────────────────────────────────────────────────────────────

  @impl true
  def handle_call(
        {:check_and_acquire, connection_id, definition, settings, caller},
        _from,
        state
      ) do
    now = System.os_time(:second)
    row = get_row(connection_id) |> refresh_rate_window(now)
    config = resolve_config(definition, settings)

    with :ok <- check_circuit(row, config, now),
         :ok <- check_rate(row, config),
         :ok <- check_concurrency(row, config) do
      updated =
        row
        |> maybe_half_open(now)
        |> Map.update!(:rate_count, &(&1 + 1))
        |> Map.update!(:slot_count, &(&1 + 1))
        |> Map.put(:failure_threshold, config.failure_threshold)

      put_row(updated)
      ref = Process.monitor(caller)

      {:reply, :ok,
       %{state | ref_pids: Map.put(state.ref_pids, ref, {caller, connection_id})}}
    else
      {:error, reason} = err ->
        emit_telemetry(reason, connection_id)
        {:reply, err, state}
    end
  end

  # ── Casts ──────────────────────────────────────────────────────────────────

  @impl true
  def handle_cast({:release, connection_id, outcome, caller}, state) do
    now = System.os_time(:second)
    state = demonitor_caller(state, caller, connection_id)
    row = get_row(connection_id)
    put_row(apply_outcome(row, outcome, now))
    {:noreply, state}
  end

  def handle_cast({:reset, connection_id}, state) do
    :ets.delete(@table, connection_id)
    {removed, remaining} =
      Enum.split_with(state.ref_pids, fn {_, {_, cid}} -> cid == connection_id end)

    Enum.each(removed, fn {ref, _} -> Process.demonitor(ref, [:flush]) end)
    {:noreply, %{state | ref_pids: Map.new(remaining)}}
  end

  def handle_cast({:set_session_ok, connection_id, ok?}, state) do
    row = get_row(connection_id)
    put_row(%{row | session_ok: ok?})
    {:noreply, state}
  end

  # ── Info ───────────────────────────────────────────────────────────────────

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    case Map.pop(state.ref_pids, ref) do
      {nil, ref_pids} ->
        {:noreply, %{state | ref_pids: ref_pids}}

      {{_caller, connection_id}, ref_pids} ->
        now = System.os_time(:second)
        row = get_row(connection_id)
        put_row(apply_outcome(row, :error, now))
        {:noreply, %{state | ref_pids: ref_pids}}
    end
  end

  # ── Private ────────────────────────────────────────────────────────────────

  defp resolve_config(definition, settings) do
    %{
      failure_threshold:
        parse_int(settings["failure_threshold"]) || definition.failure_threshold ||
          @default_failure_threshold,
      max_concurrency:
        parse_int(settings["max_concurrency"]) || definition.max_concurrency,
      rate_limit_per_minute:
        parse_int(settings["rate_limit_per_minute"]) || definition.rate_limit_per_minute
    }
  end

  defp refresh_rate_window(row, now) do
    if now - row.rate_window_start >= 60 do
      %{row | rate_count: 0, rate_window_start: now}
    else
      row
    end
  end

  defp check_circuit(%{circuit: :open, last_failure_at: lfa}, _config, now) do
    if now - lfa >= @circuit_cooldown_s, do: :ok, else: {:error, :circuit_open}
  end

  defp check_circuit(%{circuit: :half_open, slot_count: sc}, _config, _now) when sc > 0 do
    {:error, :circuit_open}
  end

  defp check_circuit(_row, _config, _now), do: :ok

  defp check_rate(_row, %{rate_limit_per_minute: nil}), do: :ok

  defp check_rate(%{rate_count: rc}, %{rate_limit_per_minute: limit}) when rc >= limit do
    {:error, :rate_limited}
  end

  defp check_rate(_row, _config), do: :ok

  defp check_concurrency(_row, %{max_concurrency: nil}), do: :ok

  defp check_concurrency(%{slot_count: sc}, %{max_concurrency: max}) when sc >= max do
    {:error, :at_capacity}
  end

  defp check_concurrency(_row, _config), do: :ok

  defp maybe_half_open(%{circuit: :open, last_failure_at: lfa} = row, now)
       when now - lfa >= @circuit_cooldown_s do
    %{row | circuit: :half_open}
  end

  defp maybe_half_open(row, _now), do: row

  defp apply_outcome(%{slot_count: sc} = row, :ok, _now) do
    was_recovering = row.circuit in [:open, :half_open]

    updated = %{row | slot_count: max(sc - 1, 0), circuit: :closed, failure_count: 0}

    if was_recovering do
      Logger.info("Circuit closed for connection #{row.id}")
      emit_telemetry(:circuit_close, row.id)
    end

    updated
  end

  defp apply_outcome(%{slot_count: sc, failure_count: fc} = row, :error, now) do
    new_fc = fc + 1
    threshold = row.failure_threshold

    new_circuit =
      cond do
        row.circuit == :half_open -> :open
        new_fc >= threshold -> :open
        true -> row.circuit
      end

    opening_now = new_circuit == :open and row.circuit != :open

    if opening_now do
      Logger.warning("Circuit opened for connection #{row.id} (#{new_fc} consecutive failures)")
      emit_telemetry(:circuit_open, row.id)
    end

    %{row |
      slot_count: max(sc - 1, 0),
      failure_count: new_fc,
      circuit: new_circuit,
      last_failure_at: if(opening_now, do: now, else: row.last_failure_at)
    }
  end

  defp demonitor_caller(state, caller, connection_id) do
    ref =
      Enum.find_value(state.ref_pids, fn
        {ref, {^caller, ^connection_id}} -> ref
        _ -> nil
      end)

    if ref do
      Process.demonitor(ref, [:flush])
      %{state | ref_pids: Map.delete(state.ref_pids, ref)}
    else
      state
    end
  end

  defp emit_telemetry(event, connection_id) do
    Emitter.emit([:contexla, :connection, event], %{}, %{connection_id: connection_id})
  end

  defp parse_int(nil), do: nil
  defp parse_int(v) when is_integer(v), do: v

  defp parse_int(v) when is_binary(v) do
    case Integer.parse(v) do
      {n, ""} -> n
      _ -> nil
    end
  end

  defp parse_int(_), do: nil
end
