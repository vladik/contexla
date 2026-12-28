defmodule Contexla.Applications.WebsiteHealth.Workers.HealthProcessorWorker do
  @moduledoc """
  Processes a completed check result through the health state machine.

  Steps:
  1. Guard: skip if monitor or page no longer exists (stale job after deletion).
  2. Upsert the HealthSlot for the check's execution dimensions.
  3. Apply the state machine transition based on health_verdict.
  4. Recompute page and monitor health_state from all active slots.
  5. Open, update, or recover HealthIssues based on the verdict.
  6. Send notifications on issue open or recovery.
  """

  use Contexla.Applications.Sdk.Worker, queue: :website_health_default, max_attempts: 3

  alias Contexla.Applications.Sdk.Runtime

  alias Contexla.Applications.WebsiteHealth.{
    CheckResult,
    Monitors,
    Pages,
    HealthSlots,
    HealthIssues
  }

  @impl true
  def perform(%Job{
        args:
          %{
            "check_result_id" => cr_id,
            "instance_id" => instance_id,
            "actor_id" => actor_id,
            "monitor_id" => monitor_id
          } = args
      }) do
    page_id = args["page_id"]
    operation = args["operation"]
    repo = Runtime.repo!()

    check_result = repo.get!(CheckResult, cr_id)

    with {:ok, monitor} <- Monitors.get(monitor_id, instance_id),
         :ok <- verify_page_exists(page_id, instance_id) do
      policy = monitor.health_policy || %{}
      stale_secs = derive_stale_secs(monitor_id, instance_id, policy)
      effective_policy = Map.put_new(policy, "stale_after_seconds", stale_secs)

      dims = %{
        monitor_id: monitor_id,
        page_id: page_id,
        instance_id: instance_id,
        operation: operation,
        browser_profile_id: check_result.browser_profile_id,
        session_profile_id: check_result.session_profile_id,
        scenario_id: check_result.scenario_id,
        identity_id: check_result.identity_id,
        location_id: check_result.location_id,
        backend_identity: check_result.backend_identity
      }

      with {:ok, slot} <- HealthSlots.get_or_create(dims),
           {:ok, updated_slot, change} <-
             HealthSlots.update_from_check(slot, check_result, effective_policy) do
        if change == :state_updated do
          recompute_aggregates(monitor_id, page_id)

          if updated_slot.active do
            process_issues(
              updated_slot.health_state,
              check_result,
              slot.id,
              monitor,
              instance_id,
              page_id,
              operation,
              actor_id
            )
          end
        end

        run_stale_detection(monitor_id)
      end
    else
      {:error, :not_found} ->
        # Monitor or page was deleted while this job was queued — nothing to process.
        :ok

      {:error, :page_not_found} ->
        :ok
    end
  end

  defp verify_page_exists(nil, _instance_id), do: :ok

  defp verify_page_exists(page_id, instance_id) do
    case Pages.get(page_id, instance_id) do
      {:ok, _} -> :ok
      {:error, :not_found} -> {:error, :page_not_found}
    end
  end

  defp run_stale_detection(monitor_id) do
    case HealthSlots.mark_stale_for_monitor(monitor_id) do
      {0, _} ->
        :ok

      {_count, stale_page_ids} ->
        Enum.each(stale_page_ids, fn pid ->
          new_state = HealthSlots.compute_page_health_state(pid)
          Pages.update_health_state(pid, new_state)
        end)

        new_monitor_state = HealthSlots.compute_monitor_health_state(monitor_id)
        Monitors.update_health_state(monitor_id, new_monitor_state)
    end
  end

  # --- Aggregate health state ---

  defp recompute_aggregates(monitor_id, nil) do
    new_monitor_state = HealthSlots.compute_monitor_health_state(monitor_id)
    Monitors.update_health_state(monitor_id, new_monitor_state)
  end

  defp recompute_aggregates(monitor_id, page_id) do
    new_page_state = HealthSlots.compute_page_health_state(page_id)
    Pages.update_health_state(page_id, new_page_state)

    new_monitor_state = HealthSlots.compute_monitor_health_state(monitor_id)
    Monitors.update_health_state(monitor_id, new_monitor_state)
  end

  # --- Issue lifecycle ---

  # `slot_state` is the threshold-confirmed aggregate state of the slot.
  # `check_result.health_verdict` is the raw per-check result.
  #
  # Distinguish two cases where slot_state is :unknown:
  #   - Actual execution failure: check verdict was :unknown (tool couldn't run) → open infra issue
  #   - Pending threshold: slot is new or below failure_threshold → no issue yet
  defp process_issues(
         slot_state,
         check_result,
         slot_id,
         monitor,
         instance_id,
         page_id,
         operation,
         actor_id
       ) do
    case {slot_state, check_result.health_verdict} do
      {:unknown, :unknown} ->
        open_infrastructure_issue(
          check_result,
          slot_id,
          monitor,
          instance_id,
          page_id,
          operation,
          actor_id
        )

      {:unknown, _} ->
        # Slot state is :unknown but verdict was not an execution failure —
        # threshold not yet crossed, don't open an issue.
        :ok

      {state, _} when state in [:failed, :degraded] ->
        open_operation_issue(
          check_result,
          slot_id,
          monitor,
          instance_id,
          page_id,
          operation,
          state,
          actor_id
        )

      {:healthy, _} ->
        recover_issues(monitor, page_id, operation, slot_id, actor_id)
    end

    :ok
  end

  defp open_infrastructure_issue(
         check_result,
         slot_id,
         monitor,
         instance_id,
         page_id,
         operation,
         actor_id
       ) do
    monitor_id = monitor.id

    fingerprint =
      HealthIssues.compute_fingerprint(monitor_id, page_id, operation, "infrastructure", nil)

    now = check_result.checked_at || DateTime.utc_now(:second)

    attrs = %{
      monitor_id: monitor_id,
      instance_id: instance_id,
      health_slot_id: slot_id,
      fingerprint: fingerprint,
      category: :worker,
      severity: :critical,
      first_observed_at: now,
      last_failed_at: now,
      context: %{
        "schema_version" => 1,
        "contributing_slot_ids" => [slot_id],
        "failure_reason" =>
          get_in(check_result.evidence, ["failure_reason"]) || "infrastructure_failure",
        "sample_check_result_id" => check_result.id
      }
    }

    case HealthIssues.open_or_update(attrs) do
      {:ok, issue, :opened} ->
        notify_opened(issue, monitor, actor_id)

      _ ->
        :ok
    end
  end

  defp open_operation_issue(
         check_result,
         slot_id,
         monitor,
         instance_id,
         page_id,
         operation,
         verdict,
         actor_id
       ) do
    monitor_id = monitor.id

    # For endpoint checks without explicit assertion_results, treat the probe verdict
    # as a single assertion keyed by operation name.
    fingerprint =
      HealthIssues.compute_fingerprint(
        monitor_id,
        page_id,
        operation,
        "#{operation}_result",
        operation
      )

    now = check_result.checked_at || DateTime.utc_now(:second)

    category =
      cond do
        verdict == :degraded -> :performance
        true -> :assertion
      end

    attrs = %{
      monitor_id: monitor_id,
      instance_id: instance_id,
      health_slot_id: slot_id,
      fingerprint: fingerprint,
      category: category,
      severity: if(verdict == :failed, do: :critical, else: :warning),
      first_observed_at: now,
      last_failed_at: now,
      context: %{
        "schema_version" => 1,
        "contributing_slot_ids" => [slot_id],
        "failure_reason" => get_in(check_result.evidence, ["failure_reason"]),
        "sample_check_result_id" => check_result.id
      }
    }

    case HealthIssues.open_or_update(attrs) do
      {:ok, issue, :opened} ->
        notify_opened(issue, monitor, actor_id)

      _ ->
        :ok
    end
  end

  defp recover_issues(monitor, page_id, operation, slot_id, actor_id) do
    monitor_id = monitor.id

    op_fingerprint =
      HealthIssues.compute_fingerprint(
        monitor_id,
        page_id,
        operation,
        "#{operation}_result",
        operation
      )

    infra_fingerprint =
      HealthIssues.compute_fingerprint(monitor_id, page_id, operation, "infrastructure", nil)

    for fp <- [op_fingerprint, infra_fingerprint] do
      case HealthIssues.maybe_recover(monitor_id, fp, slot_id) do
        {:ok, :recovered, issue} -> notify_recovered(issue, monitor, actor_id)
        _ -> :ok
      end
    end

    # Also recover any remaining open issues that list this slot as contributing
    HealthIssues.recover_all_for_slot(monitor_id, slot_id)
    |> Enum.each(fn {:ok, :recovered, issue} -> notify_recovered(issue, monitor, actor_id) end)
  end

  # --- Stale threshold derivation ---

  # Derives the stale_after_seconds from the monitor's run schedule when not set
  # explicitly in health_policy. A monitor with no schedule gets nil (no stale threshold).
  defp derive_stale_secs(monitor_id, instance_id, policy) do
    case Map.get(policy, "stale_after_seconds") do
      v when is_integer(v) ->
        v

      _ ->
        schedules = Runtime.list_schedules(monitor_id, instance_id)

        case schedules do
          [%{cron_expression: cron} | _] when is_binary(cron) ->
            case parse_cron_interval_seconds(cron) do
              {:ok, secs} -> ceil(secs * 1.5)
              _ -> nil
            end

          _ ->
            nil
        end
    end
  end

  # Parses the interval seconds from the cron expressions generated by update_schedule.
  # Only the patterns we produce are supported — arbitrary crons return :error.
  @doc false
  def parse_cron_interval_seconds(cron) do
    cron = String.trim(cron)

    cond do
      Regex.match?(~r/^\*\/(\d+) \* \* \* \*$/, cron) ->
        [_, n] = Regex.run(~r/^\*\/(\d+) \* \* \* \*$/, cron)
        {:ok, String.to_integer(n) * 60}

      Regex.match?(~r/^0 \*\/(\d+) \* \* \*$/, cron) ->
        [_, n] = Regex.run(~r/^0 \*\/(\d+) \* \* \*$/, cron)
        {:ok, String.to_integer(n) * 3600}

      cron == "0 * * * *" ->
        {:ok, 3600}

      cron == "0 0 * * *" ->
        {:ok, 86_400}

      true ->
        :error
    end
  end

  # --- Notifications ---

  defp notify_opened(issue, monitor, _actor_id) do
    group_id = get_in(monitor.notification_policy, ["group_id"])

    subject = "New #{severity_label(issue.severity)} issue: #{category_label(issue.category)}"

    body =
      "A #{issue.severity} monitoring issue has been opened.\n" <>
        "Category: #{issue.category}\n" <>
        "First observed: #{issue.first_observed_at}"

    Runtime.notify(group_id, subject, body, %{
      "issue_id" => issue.id,
      "monitor_id" => monitor.id
    })
  end

  defp notify_recovered(issue, monitor, _actor_id) do
    group_id = get_in(monitor.notification_policy, ["group_id"])

    subject = "Recovered: #{category_label(issue.category)}"

    body =
      "Monitoring issue has recovered.\n" <>
        "Category: #{issue.category}\n" <>
        "Duration: #{format_duration(issue)}"

    Runtime.notify(group_id, subject, body, %{
      "issue_id" => issue.id,
      "monitor_id" => monitor.id
    })
  end

  defp severity_label(:critical), do: "critical"
  defp severity_label(:warning), do: "warning"

  defp category_label(:assertion), do: "Assertion failure"
  defp category_label(:ssl), do: "SSL certificate expiry"
  defp category_label(:network), do: "Network error"
  defp category_label(:dns), do: "DNS failure"
  defp category_label(:timeout), do: "Timeout"
  defp category_label(:worker), do: "Infrastructure failure"
  defp category_label(:performance), do: "Performance degradation"

  defp format_duration(%{first_observed_at: _start, recovered_at: nil}), do: "ongoing"

  defp format_duration(%{first_observed_at: start, recovered_at: finish}) do
    diff = DateTime.diff(finish, start, :second)
    if diff < 60, do: "#{diff}s", else: "#{div(diff, 60)}m"
  end
end
