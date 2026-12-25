defmodule Contexla.Applications.WebsiteHealth.Workers.AnalyzeWorker do
  @moduledoc "Runs the rules engine against all check_results for a run."

  use Contexla.Applications.Sdk.Worker, queue: :website_health_default, max_attempts: 3

  alias Contexla.Applications.Sdk.{Runtime, Worker}
  alias Contexla.Applications.WebsiteHealth.{Monitors, Pages, Runs}
  alias Contexla.Applications.WebsiteHealth.Workers.NotifyWorker

  @impl true
  def perform(%Job{
        args: %{"run_id" => run_id, "instance_id" => instance_id, "actor_id" => actor_id} = args
      }) do
    results = Pages.checks_for_run(run_id)
    monitor_id = Map.get(args, "monitor_id")

    rules =
      if monitor_id do
        case Monitors.get(monitor_id, instance_id) do
          {:ok, monitor} -> monitor.global_rules || []
          _ -> []
        end
      else
        []
      end

    threshold_violations = evaluate_threshold_rules(results, rules)
    assertion_violations = collect_assertion_violations(results)
    violations = threshold_violations ++ assertion_violations

    summary = %{
      "pages_checked" => results |> Enum.map(& &1.page_id) |> Enum.uniq() |> length(),
      "results_total" => length(results),
      "violations" => violations
    }

    Runs.mark_succeeded(run_id, summary)

    Runtime.record_audit_event(actor_id, instance_id, %{
      action: "website_health.run.completed",
      resource_type: "run",
      resource_id: run_id,
      metadata: %{
        "pages_checked" => summary["pages_checked"],
        "violations" => length(violations)
      }
    })

    Runtime.broadcast("website_health:#{instance_id}", {:run_completed, run_id})

    if violations != [] do
      Ecto.Multi.new()
      |> Queue.in_multi(
        :notify,
        NotifyWorker.new(%{
          "run_id" => run_id,
          "instance_id" => instance_id,
          "actor_id" => actor_id,
          "monitor_id" => monitor_id
        })
      )
      |> Runtime.repo!().transaction()
      |> Worker.normalize_transaction()
    else
      :ok
    end
  end

  defp collect_assertion_violations(results) do
    Enum.flat_map(results, fn result ->
      (result.assertion_results || [])
      |> Enum.filter(fn ar -> Map.get(ar, "passed") == false end)
      |> Enum.map(fn ar ->
        %{
          "page_id" => result.page_id,
          "profile_name" => result.profile_name,
          "rule" => "assertion",
          "assertion_type" => Map.get(ar, "type"),
          "selector" => Map.get(ar, "selector"),
          "expected" => Map.get(ar, "expected"),
          "actual" => Map.get(ar, "actual")
        }
      end)
    end)
  end

  defp evaluate_threshold_rules(results, rules) do
    Enum.flat_map(results, fn result ->
      Enum.flat_map(rules, &check_rule(result, &1))
    end)
  end

  defp check_rule(result, %{"type" => "response_time_ms", "threshold" => threshold})
       when is_integer(threshold) do
    if result.response_time_ms && result.response_time_ms > threshold do
      [%{"page_id" => result.page_id, "rule" => "response_time_ms", "value" => result.response_time_ms, "threshold" => threshold}]
    else
      []
    end
  end

  defp check_rule(result, %{"type" => "accessibility_violations", "threshold" => threshold})
       when is_integer(threshold) do
    count = result.accessibility_violations_count || 0

    if count > threshold do
      [%{"page_id" => result.page_id, "rule" => "accessibility_violations", "value" => count, "threshold" => threshold}]
    else
      []
    end
  end

  defp check_rule(result, %{"type" => "broken_links", "threshold" => threshold})
       when is_integer(threshold) do
    count = result.broken_links_count || 0

    if count > threshold do
      [%{"page_id" => result.page_id, "rule" => "broken_links", "value" => count, "threshold" => threshold}]
    else
      []
    end
  end

  defp check_rule(result, %{"type" => "console_errors"}) do
    if result.console_errors_present do
      [%{"page_id" => result.page_id, "rule" => "console_errors"}]
    else
      []
    end
  end

  defp check_rule(_result, _rule), do: []

end
