defmodule Contexla.Applications.WebsiteHealth.Workers.RunWorker do
  @moduledoc "Creates a Run for a single Monitor and fans out one SnapshotWorker per (page × profile)."

  use Contexla.Applications.Sdk.Worker, queue: :website_health_default, max_attempts: 1

  require Logger

  alias Contexla.Applications.Sdk.{Runtime, Workflow}
  alias Contexla.Applications.WebsiteHealth.{Monitors, Pages, Runs}
  alias Contexla.Applications.WebsiteHealth.Workers.{EndpointCheckWorker, SnapshotWorker}

  @impl true
  def perform(%Job{
        args: %{"instance_id" => instance_id, "actor_id" => actor_id, "monitor_id" => monitor_id}
      }) do
    monitor = Monitors.get!(monitor_id)
    pages = Pages.list_for_monitor(monitor_id)
    browser_profile_ids = monitor.browser_profile_ids || []

    if pages == [] do
      Logger.info("WebsiteHealth RunWorker: no pages for monitor #{monitor_id}, skipping")
      :ok
    else
      fan_out(instance_id, actor_id, monitor, pages, browser_profile_ids)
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

  defp fan_out(instance_id, actor_id, monitor, pages, browser_profile_ids) do
    base_url = monitor.base_url || ""
    # triples: {page, browser_profile_id, requested_location | nil}
    triples =
      for page <- pages,
          profile_id <- browser_profile_ids,
          location <- locations_for_page(page, monitor),
          do: {page, profile_id, location}

    jobs_total = length(triples)

    if triples == [] do
      enqueue_endpoint_checks(instance_id, actor_id, monitor, pages, nil, base_url)
      :ok
    else
      initial_steps =
        for {page, profile_id, location} <- triples,
            into: %{},
            do: {"#{page.id}:#{profile_id}:#{location || "any"}", "pending"}

      case Runs.create(instance_id, actor_id, jobs_total, initial_steps, monitor_id: monitor.id) do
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
                    "monitor_session_profile_id" => monitor.session_profile_id,
                    "screenshot_storage_connection_id" => monitor.screenshot_storage_connection_id
                  })
                end)

              with {:ok, _} <- Workflow.fan_out(wf_run.id, jobs) do
                enqueue_endpoint_checks(instance_id, actor_id, monitor, pages, run, base_url)
                :ok
              end
          end
      end
    end
  end

  defp enqueue_endpoint_checks(instance_id, actor_id, monitor, pages, run, base_url) do
    # Stable reference for execution_cycle_id — when no browser Run exists (HTTP-only
    # monitors), fall back to monitor + epoch so cycle IDs remain unique per fan-out.
    run_ref = if run, do: run.id, else: "#{monitor.id}:#{System.system_time(:millisecond)}"

    # Resolve all page URLs up front so we can derive hostnames once
    urls = Enum.map(pages, fn page -> {page, page.url || build_url(base_url, page.path)} end)

    # All unique hostnames (any scheme) — used for DNS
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

    # HTTPS hostnames only — used for cert checks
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

    # http_check fans out per (page × location) so each location gets an independent probe
    http_jobs =
      for {page, url} <- urls,
          location <- locations_for_page(page, monitor) do
        EndpointCheckWorker.new(%{
          "instance_id" => instance_id,
          "actor_id" => actor_id,
          "monitor_id" => monitor.id,
          "page_id" => page.id,
          "operation" => "http_check",
          "url" => url,
          "requested_location" => location,
          "execution_cycle_id" => "#{run_ref}:#{page.id}:#{location || "any"}:http_check"
        })
      end

    cert_jobs =
      Enum.map(https_hostnames, fn hostname ->
        EndpointCheckWorker.new(%{
          "instance_id" => instance_id,
          "actor_id" => actor_id,
          "monitor_id" => monitor.id,
          "page_id" => nil,
          "operation" => "inspect_certificate",
          "hostname" => hostname,
          "port" => 443,
          "backend_identity" => "#{hostname}:443",
          "execution_cycle_id" => "#{run_ref}:#{hostname}:cert"
        })
      end)

    dns_jobs =
      Enum.map(all_hostnames, fn hostname ->
        EndpointCheckWorker.new(%{
          "instance_id" => instance_id,
          "actor_id" => actor_id,
          "monitor_id" => monitor.id,
          "page_id" => nil,
          "operation" => "resolve_dns",
          "hostname" => hostname,
          "record_type" => "A",
          "backend_identity" => "#{hostname}:dns",
          "execution_cycle_id" => "#{run_ref}:#{hostname}:dns"
        })
      end)

    domain_jobs =
      all_hostnames
      |> Enum.map(&apex_domain/1)
      |> Enum.uniq()
      |> Enum.map(fn domain ->
        EndpointCheckWorker.new(%{
          "instance_id" => instance_id,
          "actor_id" => actor_id,
          "monitor_id" => monitor.id,
          "page_id" => nil,
          "operation" => "check_domain_expiry",
          "domain" => domain,
          "backend_identity" => "#{domain}:rdap",
          "execution_cycle_id" => "#{run_ref}:#{domain}:rdap"
        })
      end)

    Enum.each(http_jobs ++ cert_jobs ++ dns_jobs ++ domain_jobs, &Queue.enqueue/1)
  end

  # Strips subdomains: "app.example.com" → "example.com".
  # Handles the common case; full PSL support is Phase 2.
  defp apex_domain(hostname) do
    parts = String.split(hostname, ".")
    if length(parts) >= 2, do: parts |> Enum.take(-2) |> Enum.join("."), else: hostname
  end
end
