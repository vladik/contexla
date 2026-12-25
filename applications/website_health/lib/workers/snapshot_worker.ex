defmodule Contexla.Applications.WebsiteHealth.Workers.SnapshotWorker do
  @moduledoc """
  Runs one Browser Tool snapshot for a single (page, profile) pair.

  Uses the async request_tool → poll pattern:
  - First run: requests the tool, stores invocation_id, reschedules.
  - Subsequent runs: polls until succeeded or failed, then saves results and
    atomically increments the run counter. The last job inserts AggregateWorker.
  """

  use Contexla.Applications.Sdk.Worker, queue: :website_health_default, max_attempts: 10

  require Logger

  alias Contexla.Applications.Sdk.{Runtime, Worker, Workflow}
  alias Contexla.Applications.WebsiteHealth.{Pages, Runs}
  alias Contexla.Applications.WebsiteHealth.Workers.{AggregateWorker, ScreenshotUploadWorker}

  @tool_id "com.contexla.tool.web-browser"
  @tool_version "0.1.0"
  @poll_delay_seconds 8

  @impl true
  def perform(%Job{args: %{"invocation_id" => inv_id} = args}) do
    %{
      "run_id" => run_id,
      "instance_id" => instance_id,
      "actor_id" => actor_id,
      "page_id" => page_id,
      "profile_name" => profile_name
    } = args

    wf_run_id = Map.get(args, "workflow_run_id")
    step_key = "#{page_id}:#{profile_name}"

    if Runs.step_status(run_id, step_key) in ["done", "failed"] do
      :ok
    else
      poll_invocation(inv_id, run_id, instance_id, actor_id, page_id, profile_name, wf_run_id, args)
    end
  end

  def perform(%Job{args: args}) do
    %{
      "run_id" => run_id,
      "instance_id" => instance_id,
      "actor_id" => actor_id,
      "page_id" => page_id,
      "profile_name" => profile_name
    } = args

    wf_run_id = Map.get(args, "workflow_run_id")
    monitor_id = Map.get(args, "monitor_id")
    base_url = Map.get(args, "base_url") || ""
    default_headers = Map.get(args, "default_headers") || %{}
    global_rules = Map.get(args, "global_rules") || []
    collect = Map.get(args, "collect") || ["screenshot", "inspect_links", "console_errors"]
    view_profile_configs = Map.get(args, "view_profile_configs") || %{}

    Runs.update_step(run_id, "#{page_id}:#{profile_name}", :running)

    case Pages.get(page_id, instance_id) do
      {:error, :not_found} ->
        {:discard, :page_not_found}

      {:ok, page} ->
        url = page.url || build_url(base_url, page.path)
        all_rules = global_rules ++ (page.rules || [])
        captures = Enum.map(collect, fn op -> %{"name" => op, "operation" => op} end)
        profile_config = Map.get(view_profile_configs, profile_name) || %{}

        input =
          %{
            "operation" => "snapshot",
            "url" => url,
            "view_profile" => profile_name,
            "captures" => captures,
            "on_partial_failure" => "continue"
          }
          |> maybe_put_assertions(all_rules)
          |> maybe_put_location(page.location)
          |> maybe_put_profile_config(profile_config)
          |> maybe_put_headers(default_headers)

        case Runtime.request_tool(actor_id, instance_id, @tool_id, @tool_version, input) do
          {:ok, invocation} ->
            new_args = Map.put(args, "invocation_id", invocation.id)
            Runtime.enqueue(__MODULE__, new_args, schedule_in: @poll_delay_seconds)
            :ok

          {:error, reason} ->
            Logger.warning("SnapshotWorker: request_tool failed: #{inspect(reason)}")
            save_result(run_id, instance_id, actor_id, page_id, monitor_id, profile_name, {:error, inspect(reason)}, args, wf_run_id)
        end
    end
  end

  defp poll_invocation(inv_id, run_id, instance_id, actor_id, page_id, profile_name, wf_run_id, args) do
    monitor_id = Map.get(args, "monitor_id")

    case Runtime.get_tool_invocation(actor_id, instance_id, inv_id) do
      {:ok, %{status: :succeeded, output: output}} ->
        save_result(run_id, instance_id, actor_id, page_id, monitor_id, profile_name, {:ok, output}, args, wf_run_id)

      {:ok, %{status: status}} when status in [:failed, :timed_out, :cancelled] ->
        save_result(run_id, instance_id, actor_id, page_id, monitor_id, profile_name, {:error, to_string(status)}, args, wf_run_id)

      {:ok, _} ->
        Runtime.enqueue(__MODULE__, args, schedule_in: @poll_delay_seconds)
        :ok

      {:error, reason} ->
        Logger.warning("SnapshotWorker: get_tool_invocation failed: #{inspect(reason)}")
        save_result(run_id, instance_id, actor_id, page_id, monitor_id, profile_name, {:error, inspect(reason)}, args, wf_run_id)
    end
  end

  defp build_url("", path), do: path
  defp build_url(base, path), do: String.trim_trailing(base, "/") <> "/" <> String.trim_leading(path, "/")

  defp maybe_put_assertions(input, rules) when is_list(rules) and rules != [] do
    Map.put(input, "assertions", rules)
  end

  defp maybe_put_assertions(input, _), do: input

  defp maybe_put_location(input, nil), do: input
  defp maybe_put_location(input, ""), do: input
  defp maybe_put_location(input, location), do: Map.put(input, "location", location)

  defp maybe_put_headers(input, headers) when map_size(headers) == 0, do: input
  defp maybe_put_headers(input, headers), do: Map.put(input, "headers", headers)

  defp maybe_put_profile_config(input, config) when map_size(config) == 0, do: input

  defp maybe_put_profile_config(input, config) do
    input
    |> then(fn i ->
      case Map.get(config, "cookies") do
        v when is_binary(v) and v != "" -> Map.put(i, "cookies", v)
        _ -> i
      end
    end)
    |> then(fn i ->
      case Map.get(config, "headers") do
        v when is_map(v) and map_size(v) > 0 ->
          existing = Map.get(i, "headers") || %{}
          Map.put(i, "headers", Map.merge(existing, v))
        _ -> i
      end
    end)
    |> then(fn i ->
      case Map.get(config, "locale") do
        v when is_binary(v) and v != "" -> Map.put(i, "locale", v)
        _ -> i
      end
    end)
  end

  defp save_result(run_id, instance_id, actor_id, page_id, monitor_id, profile_name, result, args, wf_run_id) do
    {status, response_time_ms, error, extra_opts, screenshot_base64} =
      case result do
        {:ok, output} -> extract_metrics(output)
        {:error, msg} -> {:failing, nil, msg, [], nil}
      end

    Runs.update_step(run_id, "#{page_id}:#{profile_name}",
      if(status == :healthy, do: :done, else: :failed)
    )

    if status == :failing do
      Runtime.record_audit_event(actor_id, instance_id, %{
        action: "website_health.page.failing",
        resource_type: "page",
        resource_id: page_id,
        metadata: %{"profile" => profile_name, "monitor_id" => monitor_id}
      })
    end

    record_opts = [
      run_id: run_id,
      monitor_id: monitor_id,
      profile_name: profile_name
    ] ++ extra_opts

    case Pages.record_check(page_id, instance_id, status, response_time_ms, error, record_opts) do
      {:ok, check_result} ->
        storage_conn = Map.get(args, "screenshot_storage_connection_id")
        storage_when = Map.get(args, "screenshot_storage_when") || "always"
        maybe_enqueue_screenshot_upload(check_result.id, screenshot_base64, status, instance_id, actor_id, storage_conn, storage_when)

      {:error, reason} ->
        Logger.error("SnapshotWorker: failed to record check: #{inspect(reason)}")
    end

    result = complete_job(run_id, instance_id, actor_id)

    if wf_run_id do
      Workflow.step_done(wf_run_id)
    end

    result
  end

  defp maybe_enqueue_screenshot_upload(_, nil, _, _, _, _, _), do: :ok

  defp maybe_enqueue_screenshot_upload(check_result_id, base64, status, instance_id, actor_id, storage_conn, storage_when) do
    should_upload =
      storage_conn != nil and storage_conn != "" and
        case storage_when do
          "always" -> true
          "on_failure" -> status == :failing
          "never" -> false
          _ -> false
        end

    if should_upload do
      Queue.enqueue(
        ScreenshotUploadWorker.new(%{
          "check_result_id" => check_result_id,
          "screenshot_base64" => base64,
          "storage_conn_id" => storage_conn,
          "instance_id" => instance_id,
          "actor_id" => actor_id
        })
      )
    end

    :ok
  end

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

  defp extract_metrics(%{"captures" => captures} = output) do
    partial = Map.get(output, "partial", false)

    accessibility_count =
      case get_in(captures, ["accessibility", "violations"]) do
        list when is_list(list) -> length(list)
        _ -> 0
      end

    links = get_in(captures, ["inspect_links", "links"]) || []
    broken_links_count = Enum.count(links, fn l -> Map.get(l, "broken") == true end)

    console_errors = get_in(captures, ["console_errors", "errors"]) || []
    console_errors_present = console_errors != []

    assertion_results = Map.get(output, "assertion_results") || []
    screenshot_base64 = get_in(captures, ["screenshot", "data"])

    has_assertion_failures =
      Enum.any?(assertion_results, fn r -> Map.get(r, "passed") == false end)

    status = if has_assertion_failures, do: :failing, else: :healthy

    opts = [
      accessibility_violations_count: accessibility_count,
      broken_links_count: broken_links_count,
      console_errors_present: console_errors_present,
      partial: partial,
      assertion_results: assertion_results
    ]

    {status, nil, nil, opts, screenshot_base64}
  end

  defp extract_metrics(_), do: {:failing, nil, "unexpected output format", [], nil}
end
