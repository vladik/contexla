defmodule Contexla.Applications.WebsiteHealth.Workers.RunWorker do
  @moduledoc "Creates a Run for a single Monitor and fans out one SnapshotWorker per (page × profile)."

  use Contexla.Applications.Sdk.Worker, queue: :website_health_default, max_attempts: 1

  require Logger

  alias Contexla.Applications.Sdk.{Runtime, Workflow}
  alias Contexla.Applications.WebsiteHealth.{Monitors, Pages, Runs}
  alias Contexla.Applications.WebsiteHealth.Workers.SnapshotWorker

  @impl true
  def perform(%Job{args: %{"instance_id" => instance_id, "actor_id" => actor_id, "monitor_id" => monitor_id}}) do
    monitor = Monitors.get!(monitor_id)
    pages = Pages.list_for_monitor(monitor_id)
    profiles = monitor.view_profiles || ["desktop"]

    if pages == [] or profiles == [] do
      Logger.info("WebsiteHealth RunWorker: no pages or profiles for monitor #{monitor_id}, skipping")
      :ok
    else
      fan_out(instance_id, actor_id, monitor, pages, profiles)
    end
  end

  defp fan_out(instance_id, actor_id, monitor, pages, profiles) do
    base_url = monitor.base_url || ""
    default_headers = %{}
    pairs = for page <- pages, profile <- profiles, do: {page, profile}
    jobs_total = length(pairs)

    initial_steps =
      for {page, profile} <- pairs, into: %{}, do: {"#{page.id}:#{profile}", "pending"}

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
              Enum.map(pairs, fn {page, profile} ->
                SnapshotWorker.new(%{
                  "run_id" => run.id,
                  "workflow_run_id" => wf_run.id,
                  "instance_id" => instance_id,
                  "actor_id" => actor_id,
                  "monitor_id" => monitor.id,
                  "page_id" => page.id,
                  "profile_name" => profile,
                  "base_url" => base_url,
                  "default_headers" => default_headers,
                  "global_rules" => monitor.global_rules || [],
                  "collect" => monitor.collect || ["screenshot", "inspect_links", "console_errors"],
                  "screenshot_storage_connection_id" => monitor.screenshot_storage_connection_id,
                  "screenshot_storage_when" => monitor.screenshot_storage_when || "always",
                  "view_profile_configs" => monitor.view_profile_configs || %{}
                })
              end)

            with {:ok, _} <- Workflow.fan_out(wf_run.id, jobs) do
              :ok
            end
        end
    end
  end

end
