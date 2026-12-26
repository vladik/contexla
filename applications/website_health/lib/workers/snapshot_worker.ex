defmodule Contexla.Applications.WebsiteHealth.Workers.SnapshotWorker do
  @moduledoc """
  Runs one Browser Tool snapshot for a single (page, browser_profile) pair.

  Uses the async request_tool → poll pattern:
  - First run: requests the tool, stores invocation_id, reschedules.
  - Subsequent runs: polls until succeeded or failed, then saves a CheckResult,
    enqueues HealthProcessorWorker, and atomically increments the run counter.
    The last job inserts AggregateWorker.
  """

  use Contexla.Applications.Sdk.Worker, queue: :website_health_default, max_attempts: 10

  require Logger

  alias Contexla.Applications.Sdk.{Runtime, Worker, Workflow}
  alias Contexla.Applications.WebsiteHealth.{Pages, Runs}
  alias Contexla.Applications.WebsiteHealth.Workers.{AggregateWorker, HealthProcessorWorker}

  @tool_id "com.contexla.tool.web-browser"
  @tool_version "0.1.0"
  @poll_delay_seconds 8

  @impl true
  def perform(%Job{args: %{"invocation_id" => inv_id} = args}) do
    %{
      "run_id" => run_id,
      "instance_id" => instance_id,
      "actor_id" => actor_id,
      "page_id" => page_id
    } = args

    browser_profile_id = Map.get(args, "browser_profile_id")
    wf_run_id = Map.get(args, "workflow_run_id")
    step_key = "#{page_id}:#{browser_profile_id || "default"}"

    if Runs.step_status(run_id, step_key) in ["done", "failed"] do
      :ok
    else
      poll_invocation(inv_id, run_id, instance_id, actor_id, page_id, browser_profile_id, wf_run_id, args)
    end
  end

  def perform(%Job{args: args}) do
    %{
      "run_id" => run_id,
      "instance_id" => instance_id,
      "actor_id" => actor_id,
      "page_id" => page_id
    } = args

    browser_profile_id = Map.get(args, "browser_profile_id")
    wf_run_id = Map.get(args, "workflow_run_id")
    monitor_id = Map.get(args, "monitor_id")
    base_url = Map.get(args, "base_url") || ""
    global_checks = Map.get(args, "global_checks") || []

    step_key = "#{page_id}:#{browser_profile_id || "default"}"
    Runs.update_step(run_id, step_key, :running)

    case Pages.get(page_id, instance_id) do
      {:error, :not_found} ->
        {:discard, :page_not_found}

      {:ok, page} ->
        url = page.url || build_url(base_url, page.path)
        all_checks = global_checks ++ (page.checks || [])

        input =
          %{
            "operation" => "snapshot",
            "url" => url,
            "on_partial_failure" => "continue"
          }
          |> maybe_put_assertions(all_checks)

        case Runtime.request_tool(actor_id, instance_id, @tool_id, @tool_version, input) do
          {:ok, invocation} ->
            new_args = Map.put(args, "invocation_id", invocation.id)
            Runtime.enqueue(__MODULE__, new_args, schedule_in: @poll_delay_seconds)
            :ok

          {:error, reason} ->
            Logger.warning("SnapshotWorker: request_tool failed: #{inspect(reason)}")
            save_result(run_id, instance_id, actor_id, page_id, monitor_id, browser_profile_id, {:error, inspect(reason)}, args, wf_run_id)
        end
    end
  end

  defp poll_invocation(inv_id, run_id, instance_id, actor_id, page_id, browser_profile_id, wf_run_id, args) do
    monitor_id = Map.get(args, "monitor_id")

    case Runtime.get_tool_invocation(actor_id, instance_id, inv_id) do
      {:ok, %{status: :succeeded, output: output}} ->
        save_result(run_id, instance_id, actor_id, page_id, monitor_id, browser_profile_id, {:ok, output}, args, wf_run_id)

      {:ok, %{status: status}} when status in [:failed, :timed_out, :cancelled] ->
        save_result(run_id, instance_id, actor_id, page_id, monitor_id, browser_profile_id, {:error, to_string(status)}, args, wf_run_id)

      {:ok, _} ->
        Runtime.enqueue(__MODULE__, args, schedule_in: @poll_delay_seconds)
        :ok

      {:error, reason} ->
        Logger.warning("SnapshotWorker: get_tool_invocation failed: #{inspect(reason)}")
        save_result(run_id, instance_id, actor_id, page_id, monitor_id, browser_profile_id, {:error, inspect(reason)}, args, wf_run_id)
    end
  end

  defp build_url("", path), do: path
  defp build_url(base, path), do: String.trim_trailing(base, "/") <> "/" <> String.trim_leading(path, "/")

  defp maybe_put_assertions(input, checks) when is_list(checks) and checks != [] do
    Map.put(input, "assertions", checks)
  end

  defp maybe_put_assertions(input, _), do: input

  defp maybe_put_headers(input, headers) when map_size(headers) == 0, do: input
  defp maybe_put_headers(input, headers), do: Map.put(input, "headers", headers)

  defp save_result(run_id, instance_id, actor_id, page_id, monitor_id, browser_profile_id, result, _args, wf_run_id) do
    {health_verdict, response_time_ms, evidence} = extract_metrics(result)
    step_key = "#{page_id}:#{browser_profile_id || "default"}"
    step_status = if health_verdict == :healthy, do: :done, else: :failed
    Runs.update_step(run_id, step_key, step_status)

    execution_cycle_id = "#{run_id}:#{page_id}:#{browser_profile_id || "default"}:browser"

    execution_status =
      case result do
        {:ok, _} -> "completed"
        {:error, _} -> "worker_crashed"
      end

    check_attrs = %{
      instance_id: instance_id,
      monitor_id: monitor_id,
      page_id: page_id,
      run_id: run_id,
      browser_profile_id: browser_profile_id,
      health_verdict: health_verdict,
      check_mode: "browser",
      operation: "browser_check",
      execution_status: execution_status,
      execution_cycle_id: execution_cycle_id,
      response_time_ms: response_time_ms,
      evidence: evidence,
      checked_at: DateTime.utc_now(:second)
    }

    case Pages.record_result(check_attrs) do
      {:ok, check_result} ->
        Runtime.enqueue(HealthProcessorWorker, %{
          "check_result_id" => check_result.id,
          "instance_id" => instance_id,
          "actor_id" => actor_id,
          "monitor_id" => monitor_id,
          "page_id" => page_id,
          "operation" => "browser_check"
        })

      {:error, reason} ->
        Logger.error("SnapshotWorker: failed to record result: #{inspect(reason)}")
    end

    complete_job(run_id, instance_id, actor_id)

    if wf_run_id, do: Workflow.step_done(wf_run_id)
    :ok
  end

  defp extract_metrics({:ok, output}) do
    assertion_results = Map.get(output, "assertion_results") || []
    captures = Map.get(output, "captures") || %{}
    has_failures = Enum.any?(assertion_results, fn r -> Map.get(r, "passed") == false end)
    health_verdict = if has_failures, do: :failed, else: :healthy

    performance = Map.get(output, "performance") || get_in(captures, ["performance"]) || %{}
    response_time_ms = get_in(performance, ["page_load_ms"]) || get_in(performance, ["ttfb_ms"])

    evidence = %{
      "schema_version" => 1,
      "assertion_results" => assertion_results,
      "truncated" => Map.get(output, "partial", false),
      "js_exceptions" => get_in(captures, ["console_errors", "errors"]) || [],
      "failed_network_requests" => filter_broken_links(get_in(captures, ["inspect_links", "links"]) || []),
      "performance" => performance
    }

    {health_verdict, response_time_ms, evidence}
  end

  defp extract_metrics({:error, reason}) do
    {:unknown, nil, %{"schema_version" => 1, "failure_reason" => to_string(reason)}}
  end

  defp filter_broken_links(links), do: Enum.filter(links, fn l -> Map.get(l, "broken") == true end)

  defp complete_job(run_id, instance_id, actor_id) do
    repo = Runtime.repo!()
    run_schema = Contexla.Applications.WebsiteHealth.Run

    Ecto.Multi.new()
    |> Ecto.Multi.run(:run, fn repo, _ ->
      import Ecto.Query, only: [from: 2]
      repo.update_all(from(r in run_schema, where: r.id == ^run_id), inc: [jobs_completed: 1])

      case repo.get(run_schema, run_id) do
        nil -> {:error, :run_not_found}
        run -> {:ok, run}
      end
    end)
    |> Ecto.Multi.run(:maybe_aggregate, fn _repo, %{run: run} ->
      if run.jobs_completed >= run.jobs_total do
        Queue.enqueue(
          AggregateWorker.new(%{
            "run_id" => run_id,
            "instance_id" => instance_id,
            "actor_id" => actor_id,
            "monitor_id" => run.monitor_id
          })
        )
      else
        {:ok, :not_last}
      end
    end)
    |> repo.transaction()
    |> Worker.normalize_transaction()
  end
end
