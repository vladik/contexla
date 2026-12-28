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

  alias Contexla.Applications.Sdk.{Runtime, Worker, Workflow, Browsing}
  alias Contexla.Applications.WebsiteHealth.{Pages, Runs}
  alias Contexla.Applications.WebsiteHealth.Workers.{AggregateWorker, HealthProcessorWorker}

  @tool_id "com.contexla.tool.web-browser"
  @tool_version "0.3.0"
  @poll_delay_seconds 8
  @queue_timeout_seconds 180

  @auth_header_names ~w(authorization proxy-authorization x-api-key x-auth-token)

  @impl true
  def perform(%Job{args: %{"invocation_id" => inv_id} = args}) do
    %{
      "run_id" => run_id,
      "instance_id" => instance_id,
      "actor_id" => actor_id,
      "page_id" => page_id
    } = args

    browser_profile_id = Map.get(args, "browser_profile_id")
    requested_location = Map.get(args, "requested_location")
    wf_run_id = Map.get(args, "workflow_run_id")
    step_key = "#{page_id}:#{browser_profile_id || "default"}:#{requested_location || "any"}"

    if Runs.step_status(run_id, step_key) in ["done", "failed"] do
      :ok
    else
      poll_invocation(
        inv_id,
        run_id,
        instance_id,
        actor_id,
        page_id,
        browser_profile_id,
        requested_location,
        wf_run_id,
        args
      )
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
    requested_location = Map.get(args, "requested_location")
    wf_run_id = Map.get(args, "workflow_run_id")
    monitor_id = Map.get(args, "monitor_id")
    base_url = Map.get(args, "base_url") || ""
    global_checks = Map.get(args, "global_checks") || []
    monitor_identity_id = Map.get(args, "monitor_identity_id")
    monitor_session_profile_id = Map.get(args, "monitor_session_profile_id")

    step_key = "#{page_id}:#{browser_profile_id || "default"}:#{requested_location || "any"}"
    Runs.update_step(run_id, step_key, :running)

    case Pages.get(page_id, instance_id) do
      {:error, :not_found} ->
        {:discard, :page_not_found}

      {:ok, page} ->
        url = page.url || build_url(base_url, page.path)
        all_checks = global_checks ++ (page.checks || [])
        session_profile_id = page.session_profile_id || monitor_session_profile_id
        effective_identity_id = page.identity_id || monitor_identity_id

        case load_session(session_profile_id, effective_identity_id, instance_id) do
          {:error, reason} when reason in [:unauthorized, :not_found] ->
            Runs.update_step(run_id, step_key, :failed)

            save_result(
              run_id,
              instance_id,
              actor_id,
              page_id,
              monitor_id,
              browser_profile_id,
              {:error, "browsing_config_error:#{reason}"},
              args,
              wf_run_id,
              requested_location,
              nil
            )

            :ok

          {:ok, {identity_id, identity_config, scenario_steps, session_config, scenario_id}} ->
            with :ok <- check_identity_config_safe(identity_config),
                 :ok <- check_session_config_safe(session_config),
                 :ok <- check_execution_config_safe(args) do
              browser_profile_config =
                load_browser_profile_config(browser_profile_id, instance_id)

              input =
                %{
                  "operation" => "snapshot",
                  "url" => url,
                  "on_partial_failure" => "continue"
                }
                |> maybe_put_assertions(all_checks)
                |> maybe_put_captures(all_checks)
                |> maybe_put_identity(identity_id, identity_config)
                |> maybe_put_session_config(session_config)
                |> maybe_put_scenario(scenario_steps)
                |> maybe_put_execution_config(args)
                |> maybe_put_browser_profile(browser_profile_config)

              tool_opts =
                [queue_timeout_seconds: @queue_timeout_seconds]
                |> then(fn opts ->
                  if requested_location,
                    do: Keyword.put(opts, :location, requested_location),
                    else: opts
                end)

              case Runtime.request_tool(
                     actor_id,
                     instance_id,
                     @tool_id,
                     @tool_version,
                     input,
                     tool_opts
                   ) do
                {:ok, invocation} ->
                  content_checks =
                    Enum.filter(all_checks, fn c ->
                      c["type"] in [
                        "link_set_changed",
                        "content_hash",
                        "content_region",
                        "accessibility_critical",
                        "lcp_ms",
                        "cls",
                        "inp_ms",
                        "tbt_ms",
                        "visual_regression"
                      ]
                    end)

                  new_args =
                    args
                    |> Map.put("invocation_id", invocation.id)
                    |> Map.put("r_session_profile_id", session_profile_id)
                    |> Map.put("r_identity_id", effective_identity_id)
                    |> Map.put("r_scenario_id", scenario_id)
                    |> then(fn a ->
                      if content_checks == [],
                        do: a,
                        else: Map.put(a, "content_change_checks", content_checks)
                    end)

                  Runtime.enqueue(__MODULE__, new_args, schedule_in: @poll_delay_seconds)
                  :ok

                {:error, :location_unavailable} ->
                  save_result(
                    run_id,
                    instance_id,
                    actor_id,
                    page_id,
                    monitor_id,
                    browser_profile_id,
                    {:error, :worker_unavailable},
                    args,
                    wf_run_id,
                    requested_location,
                    nil
                  )

                {:error, reason} ->
                  Logger.warning("SnapshotWorker: request_tool failed: #{inspect(reason)}")

                  save_result(
                    run_id,
                    instance_id,
                    actor_id,
                    page_id,
                    monitor_id,
                    browser_profile_id,
                    {:error, inspect(reason)},
                    args,
                    wf_run_id,
                    requested_location,
                    nil
                  )
              end
            else
              {:error, reason} ->
                Runs.update_step(run_id, step_key, :failed)

                save_result(
                  run_id,
                  instance_id,
                  actor_id,
                  page_id,
                  monitor_id,
                  browser_profile_id,
                  {:error, "identity_config_error:#{reason}"},
                  args,
                  wf_run_id,
                  requested_location,
                  nil
                )

                :ok
            end
        end
    end
  end

  defp poll_invocation(
         inv_id,
         run_id,
         instance_id,
         actor_id,
         page_id,
         browser_profile_id,
         requested_location,
         wf_run_id,
         args
       ) do
    monitor_id = Map.get(args, "monitor_id")
    content_checks = Map.get(args, "content_change_checks", [])

    storage_ctx = %{
      actor_id: actor_id,
      instance_id: instance_id,
      monitor_id: monitor_id,
      page_id: page_id,
      run_id: run_id,
      browser_profile_id: browser_profile_id || "default"
    }

    case Runtime.get_tool_invocation(actor_id, instance_id, inv_id) do
      {:ok, %{status: :succeeded, output: output} = inv} ->
        {output, baselines_to_set} = apply_content_checks(output, content_checks, storage_ctx)
        output = maybe_upload_crawl_results(output, storage_ctx)

        unless baselines_to_set == [] do
          Pages.set_content_baselines(page_id, instance_id, baselines_to_set)
        end

        save_result(
          run_id,
          instance_id,
          actor_id,
          page_id,
          monitor_id,
          browser_profile_id,
          {:ok, output},
          args,
          wf_run_id,
          requested_location,
          Map.get(inv, :location_tag)
        )

      {:ok, %{status: status} = inv} when status in [:failed, :timed_out, :cancelled] ->
        error_reason = inv.execution_status || status

        save_result(
          run_id,
          instance_id,
          actor_id,
          page_id,
          monitor_id,
          browser_profile_id,
          {:error, error_reason},
          args,
          wf_run_id,
          requested_location,
          Map.get(inv, :location_tag)
        )

      {:ok, _} ->
        Runtime.enqueue(__MODULE__, args, schedule_in: @poll_delay_seconds)
        :ok

      {:error, reason} ->
        Logger.warning("SnapshotWorker: get_tool_invocation failed: #{inspect(reason)}")

        save_result(
          run_id,
          instance_id,
          actor_id,
          page_id,
          monitor_id,
          browser_profile_id,
          {:error, inspect(reason)},
          args,
          wf_run_id,
          requested_location,
          nil
        )
    end
  end

  defp build_url("", path), do: path

  defp build_url(base, path),
    do: String.trim_trailing(base, "/") <> "/" <> String.trim_leading(path, "/")

  defp maybe_put_assertions(input, checks) when is_list(checks) and checks != [] do
    Map.put(input, "assertions", checks)
  end

  defp maybe_put_assertions(input, _), do: input

  # Adds explicit capture requests for check types that need them.
  defp maybe_put_captures(input, all_checks) do
    captures =
      []
      |> then(fn c ->
        if Enum.any?(all_checks, fn ch -> ch["type"] == "accessibility_critical" end),
          do: [%{"name" => "accessibility", "operation" => "accessibility"} | c],
          else: c
      end)
      |> then(fn c ->
        if Enum.any?(all_checks, fn ch -> ch["type"] == "visual_regression" end),
          do: [%{"name" => "screenshot", "operation" => "screenshot"} | c],
          else: c
      end)
      |> then(fn c ->
        if Enum.any?(all_checks, fn ch -> ch["type"] == "link_set_changed" end),
          do: [%{"name" => "inspect_links", "operation" => "inspect_links"} | c],
          else: c
      end)

    if captures == [], do: input, else: Map.put(input, "captures", captures)
  end

  # Loads identity config and optional session scenario from a Session Profile
  # (which composes an Identity + a BrowserScenario) or falls back to a bare Identity.
  # Returns {:ok, {identity_id, identity_config, scenario_steps, session_config, scenario_id}} or {:error, :unauthorized}.
  # Unauthorized access fails explicitly — never silently falls back to anonymous browsing.
  defp load_session(nil, identity_id, instance_id) do
    with {:ok, {resolved_id, identity_config}} <- load_identity_config(identity_id, instance_id) do
      {:ok, {resolved_id, identity_config, [], %{}, nil}}
    end
  end

  defp load_session(session_profile_id, fallback_identity_id, instance_id) do
    case Browsing.get_session_profile(instance_id, session_profile_id) do
      {:ok, session} ->
        identity_id = session.identity_id || fallback_identity_id

        with {:ok, {resolved_id, identity_config}} <-
               load_identity_config(identity_id, instance_id),
             {:ok, scenario_steps} <-
               load_scenario_steps(session.browser_scenario_id, instance_id) do
          {:ok,
           {resolved_id, identity_config, scenario_steps, session.config || %{},
            session.browser_scenario_id}}
        end

      {:error, _} = err ->
        err
    end
  end

  defp load_identity_config(nil, _instance_id), do: {:ok, {nil, %{}}}

  defp load_identity_config(identity_id, instance_id) do
    case Browsing.get_identity_profile(instance_id, identity_id) do
      {:ok, profile} -> {:ok, {identity_id, profile.config || %{}}}
      {:error, _} = err -> err
    end
  end

  defp load_scenario_steps(nil, _instance_id), do: {:ok, []}

  defp load_scenario_steps(scenario_id, instance_id) do
    case Browsing.get_browser_scenario(instance_id, scenario_id) do
      {:ok, scenario} -> {:ok, scenario.steps || []}
      {:error, _} = err -> err
    end
  end

  defp check_identity_config_safe(%{"auth_cookies" => cookies})
       when is_list(cookies) and length(cookies) > 0,
       do: {:error, :auth_cookies_not_supported}

  defp check_identity_config_safe(_), do: :ok

  # local_storage and session_storage can carry pre-authenticated state (tokens, session IDs)
  # that would be persisted in the tool invocation input. Block until a Secrets-based approach
  # is added for session seeding.
  defp check_session_config_safe(%{"local_storage" => s}) when is_map(s) and map_size(s) > 0,
    do: {:error, :local_storage_not_supported}

  defp check_session_config_safe(%{"session_storage" => s}) when is_map(s) and map_size(s) > 0,
    do: {:error, :session_storage_not_supported}

  defp check_session_config_safe(_), do: :ok

  defp maybe_put_identity(input, nil, config) when map_size(config) == 0, do: input

  defp maybe_put_identity(input, identity_id, config) do
    input
    |> then(fn i ->
      case Map.get(config, "headers") do
        h when is_map(h) and map_size(h) > 0 ->
          safe =
            Map.reject(h, fn {k, _} -> String.downcase(to_string(k)) in @auth_header_names end)

          if map_size(safe) > 0, do: Map.put(i, "headers", safe), else: i

        _ ->
          i
      end
    end)
    # auth_cookies not forwarded — not supported until a Secrets-based session approach is added
    |> then(fn i ->
      if identity_id, do: Map.put(i, "identity_profile_id", identity_id), else: i
    end)

    # authorized_origins NOT forwarded — DispatchWorker injects from the authorized profile
  end

  defp maybe_put_session_config(input, config) when map_size(config) == 0, do: input

  defp maybe_put_session_config(input, config) do
    input
    |> then(fn i ->
      case Map.get(config, "consent_cookies") do
        c when is_list(c) and length(c) > 0 ->
          existing = Map.get(i, "cookies") || []
          Map.put(i, "cookies", existing ++ c)

        _ ->
          i
      end
    end)
    |> then(fn i ->
      case Map.get(config, "local_storage") do
        s when is_map(s) and map_size(s) > 0 -> Map.put(i, "local_storage", s)
        _ -> i
      end
    end)
    |> then(fn i ->
      case Map.get(config, "session_storage") do
        s when is_map(s) and map_size(s) > 0 -> Map.put(i, "session_storage", s)
        _ -> i
      end
    end)
  end

  defp maybe_put_scenario(input, []), do: input

  defp maybe_put_scenario(input, steps) do
    Map.put(input, "scenario", %{"steps" => steps})
  end

  # Fails explicitly when proxy_url carries embedded credentials — they would be
  # persisted in the invocation input and are not permitted. Use Secrets instead.
  defp check_execution_config_safe(args) do
    case get_in(args, ["execution_config", "proxy_url"]) do
      p when is_binary(p) and p != "" ->
        case URI.parse(p) do
          %URI{userinfo: ui} when not is_nil(ui) and ui != "" ->
            {:error, :proxy_credentials_not_supported}

          _ ->
            :ok
        end

      _ ->
        :ok
    end
  end

  defp maybe_put_execution_config(input, args) do
    config = Map.get(args, "execution_config") || %{}

    input
    |> then(fn i ->
      case Map.get(config, "proxy_url") do
        p when is_binary(p) and p != "" ->
          # Credential-bearing proxy URLs are rejected in check_execution_config_safe;
          # any URL reaching here is safe to forward.
          Map.put(i, "proxy", %{"url" => p})

        _ ->
          i
      end
    end)
    |> then(fn i ->
      case Map.get(config, "ca_bundle") do
        ca when is_binary(ca) and ca != "" -> Map.put(i, "ca_bundle", ca)
        _ -> i
      end
    end)
    |> then(fn i ->
      case Map.get(config, "network_layer") do
        nl when nl in ["ipv4", "ipv6"] -> Map.put(i, "network_layer", nl)
        _ -> i
      end
    end)
  end

  defp load_browser_profile_config(nil, _), do: %{}

  defp load_browser_profile_config(profile_id, instance_id) do
    case Browsing.get_browser_profile(instance_id, profile_id) do
      {:ok, profile} -> profile.config || %{}
      _ -> %{}
    end
  end

  defp maybe_put_browser_profile(input, config) when map_size(config) == 0, do: input

  defp maybe_put_browser_profile(input, config) do
    input
    |> then(fn i ->
      w = coerce_integer(Map.get(config, "viewport_width"))
      h = coerce_integer(Map.get(config, "viewport_height"))
      dpr = Map.get(config, "device_pixel_ratio")

      case {w, h} do
        {w, h} when is_integer(w) and is_integer(h) ->
          vp = %{"width" => w, "height" => h}
          vp = if is_number(dpr), do: Map.put(vp, "device_scale_factor", dpr), else: vp
          Map.put(i, "viewport", vp)

        _ ->
          i
      end
    end)
    |> then(fn i ->
      case Map.get(config, "user_agent") do
        ua when is_binary(ua) and ua != "" -> Map.put(i, "user_agent", ua)
        _ -> i
      end
    end)
    |> then(fn i ->
      case Map.get(config, "locale") do
        loc when is_binary(loc) and loc != "" -> Map.put(i, "locale", loc)
        _ -> i
      end
    end)
    |> then(fn i ->
      case Map.get(config, "timezone") do
        tz when is_binary(tz) and tz != "" -> Map.put(i, "timezone", tz)
        _ -> i
      end
    end)
    |> then(fn i ->
      case Map.get(config, "touch") do
        v when v in [true, "true", "1"] -> Map.put(i, "touch", true)
        _ -> i
      end
    end)
    |> then(fn i ->
      case Map.get(config, "device_emulation") do
        dev when is_binary(dev) and dev != "" -> Map.put(i, "device", dev)
        _ -> i
      end
    end)
  end

  defp coerce_integer(v) when is_integer(v), do: v

  defp coerce_integer(v) when is_binary(v) do
    case Integer.parse(v) do
      {i, ""} -> i
      _ -> nil
    end
  end

  defp coerce_integer(_), do: nil

  defp save_result(
         run_id,
         instance_id,
         actor_id,
         page_id,
         monitor_id,
         browser_profile_id,
         result,
         args,
         wf_run_id,
         requested_location,
         actual_location
       ) do
    {health_verdict, response_time_ms, evidence} = extract_metrics(result)
    step_key = "#{page_id}:#{browser_profile_id || "default"}:#{requested_location || "any"}"
    step_status = if health_verdict == :healthy, do: :done, else: :failed
    Runs.update_step(run_id, step_key, step_status)

    session_profile_id = Map.get(args, "r_session_profile_id")
    identity_id = Map.get(args, "r_identity_id")
    scenario_id = Map.get(args, "r_scenario_id")

    execution_cycle_id =
      "#{run_id}:#{page_id}:#{browser_profile_id || "default"}:#{session_profile_id || "none"}:#{requested_location || "any"}:browser"

    execution_status =
      case result do
        {:ok, _} -> "completed"
        {:error, :worker_unavailable} -> "worker_unavailable"
        {:error, s} when is_atom(s) -> to_string(s)
        {:error, _} -> "worker_crashed"
      end

    check_attrs = %{
      instance_id: instance_id,
      monitor_id: monitor_id,
      page_id: page_id,
      run_id: run_id,
      browser_profile_id: browser_profile_id,
      session_profile_id: session_profile_id,
      scenario_id: scenario_id,
      identity_id: identity_id,
      location_id: requested_location,
      actual_location: actual_location,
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

  # Applies platform-side content change checks to browser tool output.
  # Returns {enriched_output, baselines_to_set} where baselines_to_set is a list
  # of %{type: _, baseline_hash: _} maps for first-run auto-capture.
  defp apply_content_checks(output, [], _storage_ctx), do: {output, []}

  defp apply_content_checks(output, content_checks, storage_ctx) do
    inspect_links_data = get_in(output, ["captures", "inspect_links"])

    {links, links_available} =
      case inspect_links_data do
        nil -> {[], false}
        data -> {Map.get(data, "links") || [], true}
      end

    link_hash = if links_available, do: compute_link_hash(links), else: nil

    {synthetic, baselines} =
      Enum.reduce(content_checks, {[], []}, fn check, {results, baselines} ->
        case check["type"] do
          "link_set_changed" ->
            if is_nil(link_hash) do
              result = %{
                "type" => "link_set_changed",
                "passed" => nil,
                "reason" => "capture_not_available"
              }

              {[result | results], baselines}
            else
              baseline = check["baseline_hash"]

              if is_nil(baseline) do
                # First run: auto-capture baseline silently; page stays healthy.
                {results, [%{type: "link_set_changed", baseline_hash: link_hash} | baselines]}
              else
                passed = link_hash == baseline

                result =
                  %{
                    "type" => "link_set_changed",
                    "passed" => passed,
                    "current_hash" => link_hash
                  }
                  |> then(fn r ->
                    if passed,
                      do: r,
                      else:
                        Map.merge(r, %{
                          "baseline_hash" => baseline,
                          "links" => Enum.map(links, fn l -> l["href"] || "" end)
                        })
                  end)

                {[result | results], baselines}
              end
            end

          "accessibility_critical" ->
            case get_in(output, ["captures", "accessibility"]) do
              nil ->
                result = %{"type" => "accessibility_critical", "passed" => nil}
                {[result | results], baselines}

              accessibility ->
                case Map.get(accessibility, "violations") do
                  violations when is_list(violations) ->
                    critical =
                      Enum.filter(violations, fn v -> Map.get(v, "impact") == "critical" end)

                    passed = critical == []

                    result =
                      %{
                        "type" => "accessibility_critical",
                        "passed" => passed,
                        "critical_count" => length(critical)
                      }
                      |> then(fn r ->
                        if passed,
                          do: r,
                          else:
                            Map.put(
                              r,
                              "violations",
                              Enum.map(critical, fn v ->
                                Map.take(v, ["id", "description", "impact"])
                              end)
                            )
                      end)

                    {[result | results], baselines}

                  _ ->
                    result = %{"type" => "accessibility_critical", "passed" => nil}
                    {[result | results], baselines}
                end
            end

          t when t in ["lcp_ms", "cls", "inp_ms", "tbt_ms"] ->
            threshold = check["threshold"]

            perf =
              Map.get(output, "performance") || get_in(output, ["captures", "performance"]) || %{}

            metric =
              case t do
                "lcp_ms" -> Map.get(perf, "lcp_ms")
                "cls" -> Map.get(perf, "cls")
                "inp_ms" -> Map.get(perf, "inp_ms") || Map.get(perf, "fid_ms")
                "tbt_ms" -> Map.get(perf, "tbt_ms")
              end

            passed =
              if is_number(metric) and is_number(threshold), do: metric <= threshold, else: nil

            result = %{
              "type" => t,
              "passed" => passed,
              "value" => metric,
              "threshold" => threshold
            }

            {[result | results], baselines}

          "visual_regression" ->
            artifact_ref = get_in(output, ["artifacts", "screenshot"])
            apply_visual_regression(check, artifact_ref, results, baselines, storage_ctx)

          _ ->
            {results, baselines}
        end
      end)

    enriched =
      if synthetic == [] do
        output
      else
        existing = Map.get(output, "assertion_results") || []
        Map.put(output, "assertion_results", existing ++ Enum.reverse(synthetic))
      end

    {enriched, Enum.reverse(baselines)}
  end

  @doc false
  def compute_link_hash(links) do
    links
    |> Enum.map(fn l -> (l["href"] || l[:href] || "") |> String.trim() |> String.downcase() end)
    |> Enum.reject(&(&1 == ""))
    |> Enum.sort()
    |> Enum.uniq()
    |> Enum.join("\n")
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
    |> then(&"sha256:#{&1}")
  end

  defp apply_visual_regression(_check, nil, results, baselines, _storage_ctx) do
    result = %{"type" => "visual_regression", "passed" => nil}
    {[result | results], baselines}
  end

  defp apply_visual_regression(check, artifact_ref, results, baselines, storage_ctx) do
    artifact_id = artifact_ref["id"]

    case Runtime.get_artifact(storage_ctx.actor_id, storage_ctx.instance_id, artifact_id) do
      {:ok, %{sha256: sha256}} ->
        current_hash = "sha256:" <> sha256
        baseline_hash = check["baseline_hash"]

        if is_nil(baseline_hash) do
          new_baseline = %{
            type: "visual_regression",
            baseline_hash: current_hash,
            baseline_artifact_id: artifact_id
          }

          {results, [new_baseline | baselines]}
        else
          passed = current_hash == baseline_hash

          result =
            %{"type" => "visual_regression", "passed" => passed, "current_hash" => current_hash}
            |> then(fn r ->
              if passed do
                r
              else
                r
                |> Map.put("baseline_hash", baseline_hash)
                |> then(fn r2 ->
                  case check["baseline_artifact_id"] do
                    nil -> r2
                    aid -> Map.put(r2, "baseline_artifact_id", aid)
                  end
                end)
              end
            end)

          {[result | results], baselines}
        end

      _ ->
        result = %{"type" => "visual_regression", "passed" => nil}
        {[result | results], baselines}
    end
  end

  defp maybe_upload_crawl_results(output, storage_ctx) do
    discovered_links = get_in(output, ["captures", "inspect_links", "links"]) || []

    if discovered_links == [] do
      output
    else
      %{
        actor_id: actor_id,
        instance_id: instance_id,
        monitor_id: mid,
        page_id: pid,
        run_id: run_id
      } = storage_ctx

      payload = Jason.encode!(%{"links" => discovered_links, "count" => length(discovered_links)})
      resource_type = "com.contexla.application.website-health/inspected_links"
      resource_id = "#{mid}:#{pid}:#{run_id}"

      case Runtime.store_artifact(actor_id, instance_id, resource_type, resource_id, %{
             filename: "inspected_links.json",
             content_type: "application/json",
             bytes: payload
           }) do
        {:ok, artifact} ->
          artifacts = Map.get(output, "artifacts") || %{}

          Map.put(
            output,
            "artifacts",
            Map.put(artifacts, "inspected_links", %{
              "id" => artifact.id,
              "filename" => artifact.filename
            })
          )

        {:error, _} ->
          artifact_errors = Map.get(output, "artifact_errors") || %{}

          Map.put(
            output,
            "artifact_errors",
            Map.put(artifact_errors, "inspected_links", "storage_failed")
          )
      end
    end
  end

  @doc false
  def extract_metrics({:ok, output}) do
    assertion_results = Map.get(output, "assertion_results") || []
    captures = Map.get(output, "captures") || %{}
    step_results = Map.get(output, "step_results") || []

    has_assertion_failures =
      Enum.any?(assertion_results, fn r -> Map.get(r, "passed") == false end)

    has_null_assertions = Enum.any?(assertion_results, fn r -> is_nil(Map.get(r, "passed")) end)
    has_step_failures = Enum.any?(step_results, fn r -> Map.get(r, "passed") == false end)
    is_partial = Map.get(output, "partial", false)

    health_verdict =
      cond do
        has_assertion_failures or has_step_failures -> :failed
        has_null_assertions -> :unknown
        # Any partial execution is inconclusive: the browser aborted before completing
        # all assertions, so passing results cannot be trusted as a healthy signal.
        is_partial -> :unknown
        true -> :healthy
      end

    performance = Map.get(output, "performance") || get_in(captures, ["performance"]) || %{}
    response_time_ms = get_in(performance, ["page_load_ms"]) || get_in(performance, ["ttfb_ms"])

    # discovered_links: hrefs extracted from the DOM (not status-verified)
    # failed_network_requests: requests that actually failed during page execution
    # These are distinct signals — do not derive one from the other.
    discovered_links = get_in(captures, ["inspect_links", "links"]) || []
    failed_network_requests = Map.get(output, "failed_network_requests") || []

    evidence = %{
      "schema_version" => 1,
      "assertion_results" => assertion_results,
      "step_results" => step_results,
      "truncated" => Map.get(output, "partial", false),
      "js_exceptions" => get_in(captures, ["console_errors", "errors"]) || [],
      "discovered_links" => discovered_links,
      "failed_network_requests" => failed_network_requests,
      "performance" => performance,
      "artifacts" => Map.get(output, "artifacts") || %{},
      "artifact_keys" => Map.get(output, "artifact_keys") || %{},
      "artifact_errors" => Map.get(output, "artifact_errors") || %{}
    }

    {health_verdict, response_time_ms, evidence}
  end

  @doc false
  def extract_metrics({:error, reason}) do
    {:unknown, nil, %{"schema_version" => 1, "failure_reason" => to_string(reason)}}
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
end
