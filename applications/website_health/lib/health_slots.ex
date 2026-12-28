defmodule Contexla.Applications.WebsiteHealth.HealthSlots do
  import Ecto.Query

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.WebsiteHealth.HealthSlot

  # Default stale window. Slots not checked within this window transition to :unknown
  # during the next monitor run. Override per-monitor via health_policy["stale_after_seconds"].
  @default_stale_seconds 86_400

  # Nullable dimension fields — used to build exact-match queries with IS NULL support
  @nullable_dims [
    :page_id,
    :browser_profile_id,
    :session_profile_id,
    :scenario_id,
    :identity_id,
    :location_id,
    :backend_identity
  ]

  # --- Slot lifecycle ---

  @doc """
  Finds the slot for the given dimensions or creates it with health_state: :unknown.

  If two processes race to create the same slot, one succeeds and the other
  falls back to a find. The unique index on the 9 dimensions (NULLS NOT DISTINCT)
  guarantees exactly one slot per execution dimension combination.
  """
  def get_or_create(dims) do
    repo = Runtime.repo!()

    case find_by_dimensions(dims, repo) do
      slot when not is_nil(slot) ->
        {:ok, slot}

      nil ->
        defaults = Enum.into(@nullable_dims, %{}, fn k -> {k, nil} end)
        attrs = Map.merge(defaults, dims)

        case %HealthSlot{} |> HealthSlot.changeset(attrs) |> repo.insert(on_conflict: :nothing) do
          {:ok, %HealthSlot{id: nil}} ->
            # Race: another process inserted first. Fetch the existing slot.
            {:ok, find_by_dimensions(dims, repo)}

          {:ok, slot} ->
            {:ok, slot}

          {:error, _} = err ->
            err
        end
    end
  end

  @doc """
  Updates slot state from a check result, applying the health state machine.

  `policy` is the monitor's health_policy map. Recognised keys:
    - `"failure_threshold"` (integer, default 1) — consecutive failures before the slot
      transitions to failed/degraded. Prevents flapping on transient errors.
    - `"recovery_threshold"` (integer, default 1) — consecutive successes required before
      transitioning back to healthy after a failure.

  Returns `{:ok, slot, :state_updated | :no_change}`.

  `:no_change` means the same execution_cycle_id was already processed (idempotent).
  For deactivated slots, returns `:no_change` without modifying state.
  """
  def update_from_check(slot, check_result, policy \\ %{})

  def update_from_check(%HealthSlot{active: false} = slot, _check_result, _policy) do
    {:ok, slot, :no_change}
  end

  def update_from_check(slot, check_result, policy) do
    cond do
      slot.execution_cycle_id == check_result.execution_cycle_id ->
        {:ok, slot, :no_change}

      # Discard delayed older observations — a result checked before the slot's
      # last_checked_at carries stale state and must not overwrite a newer verdict.
      not is_nil(slot.last_checked_at) and not is_nil(check_result.checked_at) and
          DateTime.compare(check_result.checked_at, slot.last_checked_at) == :lt ->
        {:ok, slot, :no_change}

      true ->
        apply_verdict(slot, check_result, policy)
    end
  end

  @doc "Recomputes the aggregate health_state for a page from its active slots."
  def compute_page_health_state(page_id) do
    now = DateTime.utc_now(:second)

    from(s in HealthSlot,
      where: s.page_id == ^page_id and s.active == true,
      select: %{state: s.health_state, stale_after: s.stale_after}
    )
    |> Runtime.repo!().all()
    |> Enum.map(&effective_state(&1, now))
    |> aggregate_states()
  end

  @doc "Recomputes the aggregate health_state for a monitor from all its active slots."
  def compute_monitor_health_state(monitor_id) do
    now = DateTime.utc_now(:second)

    from(s in HealthSlot,
      where: s.monitor_id == ^monitor_id and s.active == true,
      select: %{state: s.health_state, stale_after: s.stale_after}
    )
    |> Runtime.repo!().all()
    |> Enum.map(&effective_state(&1, now))
    |> aggregate_states()
  end

  # Treats a slot as :unknown if its stale_after deadline has passed.
  # This means staleness is detected at read time, even when no new checks arrive.
  defp effective_state(%{stale_after: sa, state: state}, now) when not is_nil(sa) do
    if DateTime.compare(sa, now) == :lt, do: :unknown, else: state
  end

  defp effective_state(%{state: state}, _now), do: state

  @doc "Deactivates a slot and records the reason (e.g. 'configuration_removed')."
  def deactivate(slot_id, reason) do
    repo = Runtime.repo!()

    case repo.get(HealthSlot, slot_id) do
      nil ->
        {:error, :not_found}

      slot ->
        slot
        |> HealthSlot.deactivate_changeset(reason)
        |> repo.update()
    end
  end

  @doc "Marks all active slots past their stale_after timestamp as :unknown."
  def mark_stale_as_unknown do
    now = DateTime.utc_now(:second)

    from(s in HealthSlot,
      where:
        s.active == true and not is_nil(s.stale_after) and s.stale_after < ^now and
          s.health_state != :unknown
    )
    |> Runtime.repo!().update_all(set: [health_state: :unknown])
  end

  @doc "Returns all active slots for a monitor."
  def active_for_monitor(monitor_id) do
    from(s in HealthSlot,
      where: s.monitor_id == ^monitor_id and s.active == true,
      order_by: [asc: s.operation, asc: s.inserted_at]
    )
    |> Runtime.repo!().all()
  end

  @doc "Returns all active slots for a page."
  def active_for_page(page_id) do
    from(s in HealthSlot,
      where: s.page_id == ^page_id and s.active == true,
      order_by: [asc: s.operation, asc: s.inserted_at]
    )
    |> Runtime.repo!().all()
  end

  @doc """
  Marks all active slots for a monitor that are past `stale_after` as :unknown.

  Returns `{count, affected_page_ids}` so the caller can recompute aggregate states.
  Called from `HealthProcessorWorker` on every check to piggyback staleness detection
  onto the existing processing pipeline.
  """
  def mark_stale_for_monitor(monitor_id) do
    now = DateTime.utc_now(:second)
    repo = Runtime.repo!()

    stale_pairs =
      from(s in HealthSlot,
        where:
          s.monitor_id == ^monitor_id and s.active == true and
            not is_nil(s.stale_after) and s.stale_after < ^now and
            s.health_state != :unknown,
        select: {s.id, s.page_id}
      )
      |> repo.all()

    if stale_pairs == [] do
      {0, []}
    else
      ids = Enum.map(stale_pairs, fn {id, _} -> id end)

      page_ids =
        stale_pairs |> Enum.map(fn {_, pid} -> pid end) |> Enum.reject(&is_nil/1) |> Enum.uniq()

      {count, _} =
        from(s in HealthSlot, where: s.id in ^ids)
        |> repo.update_all(set: [health_state: :unknown])

      {count, page_ids}
    end
  end

  # --- Internal ---

  defp apply_verdict(slot, %{health_verdict: :unknown} = cr, policy) do
    now = DateTime.utc_now(:second)
    stale_secs = Map.get(policy, "stale_after_seconds", @default_stale_seconds)
    stale_after = if is_integer(stale_secs), do: DateTime.add(now, stale_secs), else: nil

    changes = %{
      health_state: :unknown,
      last_check_result_id: cr.id,
      execution_cycle_id: cr.execution_cycle_id,
      last_checked_at: now,
      stale_after: stale_after
      # consecutive counters preserved — unknown is not a signal
      # last_confirmed_verdict preserved
    }

    case Ecto.Changeset.change(slot, changes) |> Runtime.repo!().update() do
      {:ok, updated} -> {:ok, updated, :state_updated}
      err -> err
    end
  end

  defp apply_verdict(slot, %{health_verdict: verdict} = cr, policy)
       when verdict in [:healthy, :degraded, :failed] do
    now = DateTime.utc_now(:second)
    failure_threshold = Map.get(policy, "failure_threshold", 1)
    recovery_threshold = Map.get(policy, "recovery_threshold", 1)
    stale_secs = Map.get(policy, "stale_after_seconds", @default_stale_seconds)
    stale_after = if is_integer(stale_secs), do: DateTime.add(now, stale_secs), else: nil

    {new_successes, new_failures} =
      case verdict do
        :healthy -> {slot.consecutive_successes + 1, 0}
        _ -> {0, slot.consecutive_failures + 1}
      end

    # Apply thresholds before transitioning state.
    # A slot stays in its current state until the threshold is crossed,
    # preventing flapping on transient failures or brief recoveries.
    new_state =
      cond do
        verdict == :healthy and new_successes >= recovery_threshold -> :healthy
        verdict == :healthy -> slot.health_state
        new_failures >= failure_threshold -> verdict
        true -> slot.health_state
      end

    changes = %{
      health_state: new_state,
      last_confirmed_verdict: verdict,
      consecutive_successes: new_successes,
      consecutive_failures: new_failures,
      last_check_result_id: cr.id,
      execution_cycle_id: cr.execution_cycle_id,
      last_checked_at: now,
      stale_after: stale_after
    }

    changes =
      case verdict do
        :healthy -> Map.put(changes, :last_healthy_at, now)
        _ -> Map.put(changes, :last_failed_at, now)
      end

    case Ecto.Changeset.change(slot, changes) |> Runtime.repo!().update() do
      {:ok, updated} -> {:ok, updated, :state_updated}
      err -> err
    end
  end

  defp find_by_dimensions(dims, repo) do
    @nullable_dims
    |> Enum.reduce(
      from(s in HealthSlot,
        where: s.monitor_id == ^dims.monitor_id and s.operation == ^dims.operation
      ),
      fn dim, q -> nullable_eq(q, dim, Map.get(dims, dim)) end
    )
    |> repo.one()
  end

  defp nullable_eq(q, field, nil) do
    from(s in q, where: is_nil(field(s, ^field)))
  end

  defp nullable_eq(q, field, value) do
    from(s in q, where: field(s, ^field) == ^value)
  end

  @doc false
  def aggregate_states([]), do: :unknown

  @doc false
  def aggregate_states(states) do
    cond do
      :failed in states -> :failed
      :unknown in states -> :unknown
      :degraded in states -> :degraded
      true -> :healthy
    end
  end
end
