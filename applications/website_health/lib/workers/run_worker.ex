defmodule Contexla.Applications.WebsiteHealth.Workers.RunWorker do
  @moduledoc "Creates a Run for a single Monitor and fans out one SnapshotWorker per (page × profile)."

  use Contexla.Applications.Sdk.Worker,
    queue: :website_health_default,
    max_attempts: 1,
    unique: [period: 300, states: [:available, :scheduled, :executing], keys: [:monitor_id]]

  require Logger

  alias Contexla.Applications.Sdk.{Runtime, Workflow}
  alias Contexla.Applications.WebsiteHealth.{Monitors, Pages, Runs}
  alias Contexla.Applications.WebsiteHealth.Workers.{EndpointCheckWorker, SnapshotWorker}

  @impl true
  def perform(%Job{
        args: %{"instance_id" => instance_id, "actor_id" => actor_id, "monitor_id" => monitor_id}
      }) do
    case Monitors.get(monitor_id, instance_id) do
      {:error, :not_found} ->
        {:error, :monitor_not_found}

      {:ok, %{operational_state: :paused} = monitor} ->
        Logger.info("WebsiteHealth RunWorker: monitor #{monitor.id} is paused, skipping cycle")
        :ok

      {:ok, monitor} ->
        case Runs.latest_for_monitor(monitor_id) do
          %{status: :running} ->
            Logger.info(
              "WebsiteHealth RunWorker: monitor #{monitor_id} has an active run, skipping cycle"
            )

            :ok

          _ ->
            pages = Pages.list_for_monitor(monitor_id)

            if pages == [] do
              create_no_pages_run(instance_id, actor_id, monitor_id)
            else
              browser_profile_ids = effective_browser_profiles(monitor)
              fan_out(instance_id, actor_id, monitor, pages, browser_profile_ids)
            end
        end
    end
  end

  defp build_url("", path), do: path

  defp build_url(base, path),
    do: String.trim_trailing(base, "/") <> "/" <> String.trim_leading(path, "/")

  # Returns the list of requested locations for a page × monitor combination:
  #   - Page-level location_id overrides everything (single-element list).
  #   - Monitor location_policy "specific" mode expands into one entry per location.
  #   - Nil (unrestricted) is represented as [nil] so the fan-out still produces one job.
  defp locations_for_page(page, monitor) do
    cond do
      is_binary(page.location_id) and page.location_id != "" ->
        [page.location_id]

      is_map(monitor.location_policy) and
        monitor.location_policy["mode"] == "specific" and
        is_list(monitor.location_policy["locations"]) and
          monitor.location_policy["locations"] != [] ->
        monitor.location_policy["locations"]

      true ->
        [nil]
    end
  end

  # Derives effective browser profile IDs from monitor config.
  # Explicit mode takes precedence over profile list:
  #   - mode == "http" → [] regardless of browser_profile_ids
  #   - mode == "browser" with named profiles → those profiles
  #   - mode == "browser" with no profiles → [nil] (default browser execution)
  #   - no explicit mode: infer from browser_profile_ids (non-empty → browser, else http)
  @doc false
  def effective_browser_profiles(%{execution_config: %{"mode" => "http"}}) do
    []
  end

  def effective_browser_profiles(%{
        execution_config: %{"mode" => "browser"},
        browser_profile_ids: ids
      })
      when is_list(ids) and ids != [] do
    ids
  end

  def effective_browser_profiles(%{execution_config: %{"mode" => "browser"}}) do
    [nil]
  end

  def effective_browser_profiles(%{browser_profile_ids: ids}) when is_list(ids) and ids != [] do
    ids
  end

  def effective_browser_profiles(_monitor) do
    []
  end

  # Creates a Run immediately marked failed when the monitor has no pages configured.
  defp create_no_pages_run(instance_id, actor_id, monitor_id) do
    Logger.info(
      "WebsiteHealth RunWorker: no pages for monitor #{monitor_id}, creating failed run"
    )

    case Runs.create(instance_id, actor_id, 0, %{}, monitor_id: monitor_id) do
      {:ok, run} -> Runs.mark_failed(run.id, "no_pages_configured")
      {:error, reason} -> {:error, reason}
    end
  end

  defp fan_out(instance_id, actor_id, monitor, pages, browser_profile_ids) do
    base_url = monitor.base_url || ""

    # Stable epoch-based reference for endpoint execution_cycle_ids.
    # Created once per fan-out so all endpoint checks in this cycle share the same prefix.
    run_ref = "#{monitor.id}:#{System.system_time(:millisecond)}"

    # triples: {page, browser_profile_id | nil, requested_location | nil}
    triples =
      for page <- pages,
          profile_id <- browser_profile_ids,
          location <- locations_for_page(page, monitor),
          do: {page, profile_id, location}

    {http_specs, cert_specs, dns_specs} =
      build_endpoint_specs(instance_id, actor_id, monitor, pages, run_ref, base_url)

    all_endpoint_specs = http_specs ++ cert_specs ++ dns_specs

    endpoint_steps =
      Map.new(all_endpoint_specs, fn spec -> {spec["execution_cycle_id"], "pending"} end)

    if triples == [] do
      # HTTP-only: create a Run tracking only endpoint checks
      endpoint_total = length(all_endpoint_specs)

      case Runs.create(instance_id, actor_id, endpoint_total, endpoint_steps,
             monitor_id: monitor.id
           ) do
        {:error, reason} ->
          {:error, reason}

        {:ok, run} ->
          enqueue_endpoint_jobs(all_endpoint_specs, run.id)
          :ok
      end
    else
      # Browser + endpoint: create Run tracking both browser and endpoint jobs
      browser_steps =
        for {page, profile_id, location} <- triples,
            into: %{},
            do: {"#{page.id}:#{profile_id || "default"}:#{location || "any"}", "pending"}

      all_steps = Map.merge(browser_steps, endpoint_steps)
      jobs_total = length(triples) + length(all_endpoint_specs)

      case Runs.create(instance_id, actor_id, jobs_total, all_steps, monitor_id: monitor.id) do
        {:error, reason} ->
          {:error, reason}

        {:ok, run} ->
          case Workflow.start("website_health.check", application_instance_id: instance_id) do
            {:error, reason} ->
              Runs.mark_failed(run.id, reason)
              {:error, reason}

            {:ok, wf_run} ->
              Runtime.record_audit_event(actor_id, instance_id, %{
                action: "website_health.run.started",
                resource_type: "run",
                resource_id: run.id,
                metadata: %{"jobs_total" => jobs_total, "monitor_id" => monitor.id}
              })

              jobs =
                Enum.map(triples, fn {page, profile_id, location} ->
                  SnapshotWorker.new(%{
                    "run_id" => run.id,
                    "workflow_run_id" => wf_run.id,
                    "instance_id" => instance_id,
                    "actor_id" => actor_id,
                    "monitor_id" => monitor.id,
                    "page_id" => page.id,
                    "browser_profile_id" => profile_id,
                    "requested_location" => location,
                    "base_url" => base_url,
                    "execution_config" => monitor.execution_config || %{},
                    "global_checks" => monitor.global_checks || [],
                    "monitor_identity_id" => monitor.identity_id,
                    "monitor_session_profile_id" => monitor.session_profile_id
                  })
                end)

              with {:ok, _} <- Workflow.fan_out(wf_run.id, jobs) do
                enqueue_endpoint_jobs(all_endpoint_specs, run.id)
                :ok
              end
          end
      end
    end
  end

  # Builds endpoint job arg maps (without run_id — added during enqueue).
  defp build_endpoint_specs(instance_id, actor_id, monitor, pages, run_ref, base_url) do
    urls = Enum.map(pages, fn page -> {page, page.url || build_url(base_url, page.path)} end)

    all_hostnames =
      urls
      |> Enum.map(fn {_, url} ->
        case URI.parse(url) do
          %URI{host: h} when is_binary(h) and h != "" -> h
          _ -> nil
        end
      end)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    https_hostnames =
      urls
      |> Enum.map(fn {_, url} ->
        case URI.parse(url) do
          %URI{scheme: "https", host: h} when is_binary(h) and h != "" -> h
          _ -> nil
        end
      end)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    http_specs =
      for {page, url} <- urls,
          location <- locations_for_page(page, monitor) do
        %{
          "instance_id" => instance_id,
          "actor_id" => actor_id,
          "monitor_id" => monitor.id,
          "page_id" => page.id,
          "operation" => "http_check",
          "url" => url,
          "requested_location" => location,
          "execution_cycle_id" => "#{run_ref}:#{page.id}:#{location || "any"}:http_check"
        }
      end

    cert_specs =
      Enum.map(https_hostnames, fn hostname ->
        %{
          "instance_id" => instance_id,
          "actor_id" => actor_id,
          "monitor_id" => monitor.id,
          "page_id" => nil,
          "operation" => "inspect_certificate",
          "hostname" => hostname,
          "port" => 443,
          "backend_identity" => "#{hostname}:443",
          "execution_cycle_id" => "#{run_ref}:#{hostname}:cert"
        }
      end)

    dns_specs =
      Enum.map(all_hostnames, fn hostname ->
        %{
          "instance_id" => instance_id,
          "actor_id" => actor_id,
          "monitor_id" => monitor.id,
          "page_id" => nil,
          "operation" => "resolve_dns",
          "hostname" => hostname,
          "record_type" => "A",
          "backend_identity" => "#{hostname}:dns",
          "execution_cycle_id" => "#{run_ref}:#{hostname}:dns"
        }
      end)

    {http_specs, cert_specs, dns_specs}
  end

  defp enqueue_endpoint_jobs(specs, run_id) do
    Enum.each(specs, fn spec ->
      Queue.enqueue(EndpointCheckWorker.new(Map.put(spec, "run_id", run_id)))
    end)
  end
end
