defmodule Contexla.Applications.WebsiteHealth.Workers.RunWorker do
  @moduledoc "Triggered by platform scheduler. Creates a Run and fans out one SnapshotWorker per (page × profile)."

  use Contexla.Applications.Sdk.Worker, queue: :website_health_default, max_attempts: 1

  require Logger

  alias Contexla.Applications.Sdk.{Runtime, Workflow}
  alias Contexla.Applications.WebsiteHealth.{Pages, Runs}
  alias Contexla.Applications.WebsiteHealth.Workers.SnapshotWorker

  @impl true
  def perform(%Job{args: %{"instance_id" => instance_id, "actor_id" => actor_id}}) do
    pages = Pages.list(instance_id)
    instance_config = load_config(actor_id, instance_id)
    profiles = Map.get(instance_config, "view_profiles") || ["desktop"]

    if pages == [] or profiles == [] do
      Logger.info("WebsiteHealth RunWorker: no pages or profiles for #{instance_id}, skipping")
      :ok
    else
      fan_out(instance_id, actor_id, pages, profiles)
    end
  end

  defp fan_out(instance_id, actor_id, pages, profiles) do
    pairs = for page <- pages, profile <- profiles, do: {page, profile}
    jobs_total = length(pairs)

    initial_steps =
      for {page, profile} <- pairs, into: %{}, do: {"#{page.id}:#{profile}", "pending"}

    case Runs.create(instance_id, actor_id, jobs_total, initial_steps) do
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
              metadata: %{"jobs_total" => jobs_total}
            })

            jobs =
              Enum.map(pairs, fn {page, profile} ->
                SnapshotWorker.new(%{
                  "run_id" => run.id,
                  "workflow_run_id" => wf_run.id,
                  "instance_id" => instance_id,
                  "actor_id" => actor_id,
                  "page_id" => page.id,
                  "profile_name" => profile
                })
              end)

            with {:ok, _} <- Workflow.fan_out(wf_run.id, jobs) do
              :ok
            end
        end
    end
  end

  defp load_config(actor_id, instance_id) do
    case Runtime.get_instance(actor_id, instance_id) do
      {:ok, instance} -> instance.config || %{}
      _ -> %{}
    end
  end
end
