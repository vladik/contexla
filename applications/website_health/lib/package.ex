defmodule Contexla.Applications.WebsiteHealth.Package do
  @moduledoc "Website Health application package."
  @behaviour Contexla.Applications.Sdk.Application
  use Contexla.Applications.Sdk.Manifest

  alias Contexla.Applications.Sdk.{Instance, Runtime}

  alias Contexla.Applications.WebsiteHealth.{
    Monitors,
    Pages,
    ScheduledOperations,
    HealthSlots,
    HealthIssues
  }

  alias Contexla.Applications.WebsiteHealth.Workers.{InstanceRunWorker, RunWorker}

  @impl true
  def validate_instance_config(config) when is_map(config), do: {:ok, config}
  def validate_instance_config(_), do: {:error, {:invalid_config, "config must be a map"}}

  @impl true
  def migrate_install(repo) do
    Ecto.Adapters.SQL.query!(repo, "CREATE SCHEMA IF NOT EXISTS contexla_website_health", [])

    migrations_path =
      :contexla_website_health
      |> :code.priv_dir()
      |> to_string()
      |> Path.join("repo/migrations")

    Ecto.Migrator.run(repo, migrations_path, :up,
      all: true,
      prefix: "contexla_website_health",
      log: false
    )

    :ok
  rescue
    error ->
      require Logger
      Logger.error("WebsiteHealth migrate_install failed: #{inspect(error)}")
      {:error, :migration_failed}
  end

  # --- Monitor operations ---

  @impl true
  def execute_operation("website_health.create_monitor", %Instance{} = instance, params) do
    base_url = String.trim(Map.get(params, "base_url", ""))

    if base_url != "" and not valid_base_url?(base_url) do
      {:error, {:invalid_base_url, "base_url must start with http:// or https://"}}
    else
      attrs =
        params
        |> Map.take([
          "name",
          "base_url",
          "connection_id",
          "browser_profile_ids",
          "identity_id",
          "routing_profile_id",
          "global_checks",
          "health_policy",
          "execution_config",
          "notification_policy",
          "location_policy",
          "retry_policy"
        ])

      case Monitors.create(instance.id, attrs) do
        {:ok, monitor} -> {:ok, %{"monitor_id" => monitor.id, "name" => monitor.name}}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  def execute_operation(
        "website_health.update_monitor",
        %Instance{} = instance,
        %{"monitor_id" => monitor_id} = params
      ) do
    with {:ok, monitor} <- Monitors.get(monitor_id, instance.id) do
      attrs =
        params
        |> Map.take([
          "name",
          "base_url",
          "connection_id",
          "browser_profile_ids",
          "identity_id",
          "session_profile_id",
          "routing_profile_id",
          "global_checks",
          "health_policy",
          "execution_config",
          "notification_policy",
          "location_policy",
          "retry_policy"
        ])

      case Monitors.update(monitor, attrs) do
        {:ok, _} -> {:ok, %{"updated" => true}}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  def execute_operation("website_health.delete_monitor", %Instance{} = instance, %{
        "monitor_id" => monitor_id
      }) do
    with {:ok, _monitor} <- Monitors.get(monitor_id, instance.id) do
      deactivate_monitor_slots(monitor_id)

      ScheduledOperations.delete_for_monitor(monitor_id)

      schedules = Runtime.list_schedules(monitor_id, instance.id)

      Enum.each(schedules, fn s ->
        Runtime.delete_schedule(instance.actor_id, instance.id, s.id)
      end)

      case Monitors.delete(monitor_id, instance.id) do
        {:ok, _} -> {:ok, %{"deleted" => true}}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  def execute_operation("website_health.run_monitor", %Instance{} = instance, %{
        "monitor_id" => monitor_id
      }) do
    with {:ok, _monitor} <- Monitors.get(monitor_id, instance.id) do
      Runtime.enqueue(RunWorker, %{
        "instance_id" => instance.id,
        "actor_id" => instance.actor_id,
        "monitor_id" => monitor_id
      })

      {:ok, %{"queued" => true}}
    end
  end

  # Defensive fallback: schedule fires without monitor_id (e.g. created by an older code version).
  # Return a clear error rather than silently falling through to :unsupported_operation.
  def execute_operation("website_health.run_monitor", _instance, params) do
    require Logger

    Logger.error(
      "website_health.run_monitor called without monitor_id — delete and recreate the schedule. Params: #{inspect(params)}"
    )

    {:error,
     {:missing_monitor_id, "schedule is missing monitor_id in args — recreate the schedule"}}
  end

  def execute_operation("website_health.run_all_monitors", %Instance{} = instance, _input) do
    Runtime.enqueue(InstanceRunWorker, %{
      "instance_id" => instance.id,
      "actor_id" => instance.actor_id
    })

    {:ok, %{"queued" => true}}
  end

  def execute_operation("website_health.import_sitemap", %Instance{} = instance, %{
        "monitor_id" => monitor_id
      }) do
    alias Contexla.Applications.WebsiteHealth.Workers.SitemapWorker

    with {:ok, _monitor} <- Monitors.get(monitor_id, instance.id) do
      Runtime.enqueue(SitemapWorker, %{
        "monitor_id" => monitor_id,
        "instance_id" => instance.id,
        "actor_id" => instance.actor_id
      })

      {:ok, %{"queued" => true}}
    end
  end

  # --- Page operations ---

  def execute_operation("website_health.add_page", %Instance{} = instance, params) do
    %{"monitor_id" => monitor_id, "name" => name, "path" => path} = params
    url = Map.get(params, "url")
    attrs = %{"name" => name, "path" => path, "url" => url}

    with {:ok, _monitor} <- Monitors.get(monitor_id, instance.id) do
      case Pages.add(monitor_id, instance.id, attrs) do
        {:ok, page} -> {:ok, %{"page_id" => page.id, "name" => page.name}}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  def execute_operation("website_health.remove_page", %Instance{} = instance, %{
        "page_id" => page_id
      }) do
    deactivate_page_slots(page_id)

    case Pages.remove(page_id, instance.id) do
      {:ok, _} -> {:ok, %{"removed" => true}}
      {:error, reason} -> {:error, reason}
    end
  end

  def execute_operation("website_health.propose_checks", %Instance{} = instance, %{
        "page_id" => page_id
      }) do
    alias Contexla.Applications.WebsiteHealth.Workers.ProposeChecksWorker

    with {:ok, _page} <- Pages.get(page_id, instance.id) do
      Runtime.enqueue(ProposeChecksWorker, %{
        "page_id" => page_id,
        "instance_id" => instance.id,
        "actor_id" => instance.actor_id
      })

      {:ok, %{"queued" => true}}
    end
  end

  def execute_operation(
        "website_health.update_check",
        %Instance{} = instance,
        %{"page_id" => page_id} = params
      ) do
    attrs =
      %{}
      |> then(fn a ->
        if Map.has_key?(params, "checks"), do: Map.put(a, "checks", params["checks"]), else: a
      end)
      |> then(fn a ->
        if Map.has_key?(params, "location_id"),
          do: Map.put(a, "location_id", params["location_id"]),
          else: a
      end)
      |> then(fn a ->
        if Map.has_key?(params, "identity_id"),
          do: Map.put(a, "identity_id", params["identity_id"]),
          else: a
      end)
      |> then(fn a ->
        if Map.has_key?(params, "session_profile_id"),
          do: Map.put(a, "session_profile_id", params["session_profile_id"]),
          else: a
      end)
      |> then(fn a ->
        if Map.has_key?(params, "crawl_config"),
          do: Map.put(a, "crawl_config", params["crawl_config"]),
          else: a
      end)

    case Pages.update_check(page_id, instance.id, attrs) do
      {:ok, page} -> {:ok, %{"page_id" => page.id}}
      {:error, reason} -> {:error, reason}
    end
  end

  # --- Schedule operations ---

  def execute_operation("website_health.update_schedule", %Instance{} = instance, %{
        "monitor_id" => monitor_id,
        "cron_expression" => cron
      }) do
    with {:ok, _monitor} <- Monitors.get(monitor_id, instance.id) do
      schedules = Runtime.list_schedules(monitor_id, instance.id)

      result =
        case schedules do
          [%{id: schedule_id} | _] ->
            Runtime.update_schedule(instance.actor_id, instance.id, schedule_id, %{
              cron_expression: cron,
              args: %{"monitor_id" => monitor_id}
            })

          [] ->
            Runtime.create_schedule(instance.actor_id, instance.id, %{
              operation_id: "website_health.run_monitor",
              cron_expression: cron,
              resource_id: monitor_id,
              args: %{"monitor_id" => monitor_id}
            })
        end

      case result do
        {:ok, _} -> {:ok, %{"scheduled" => true}}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  def execute_operation("website_health.delete_schedule", %Instance{} = instance, %{
        "monitor_id" => monitor_id
      }) do
    with {:ok, _monitor} <- Monitors.get(monitor_id, instance.id) do
      schedules = Runtime.list_schedules(monitor_id, instance.id)

      Enum.each(schedules, fn s ->
        Runtime.delete_schedule(instance.actor_id, instance.id, s.id)
      end)

      {:ok, %{"deleted" => true}}
    end
  end

  # --- Query operations ---

  def execute_operation("website_health.get_status", %Instance{} = instance, _input) do
    monitors = Monitors.list(instance.id)

    statuses =
      Enum.map(monitors, fn monitor ->
        pages = Pages.list_for_monitor(monitor.id)
        latest = Pages.latest_results_for_monitor(monitor.id)

        page_statuses =
          Enum.map(pages, fn page ->
            result = Map.get(latest, page.id)

            %{
              "page_id" => page.id,
              "name" => page.name,
              "path" => page.path,
              "health_verdict" =>
                if(result, do: to_string(result.health_verdict), else: "unknown"),
              "response_time_ms" => result && result.response_time_ms,
              "last_checked_at" => result && result.checked_at
            }
          end)

        %{
          "monitor_id" => monitor.id,
          "name" => monitor.name,
          "pages" => page_statuses
        }
      end)

    {:ok, %{"monitors" => statuses}}
  end

  # --- Scheduled operation management ---

  def execute_operation("website_health.set_operation_schedule", %Instance{} = instance, params) do
    %{"monitor_id" => monitor_id, "operation_type" => op_type, "cron_expression" => cron} = params

    with {:ok, _monitor} <- Monitors.get(monitor_id, instance.id) do
      ScheduledOperations.upsert(monitor_id, instance.id, op_type, %{
        cron_expression: cron,
        enabled: true,
        paused: false
      })
      |> case do
        {:ok, _} -> {:ok, %{"scheduled" => true}}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  def execute_operation("website_health.pause_monitor_operations", %Instance{} = instance, %{
        "monitor_id" => monitor_id
      }) do
    with {:ok, _monitor} <- Monitors.get(monitor_id, instance.id) do
      ScheduledOperations.pause(monitor_id)
      {:ok, %{"paused" => true}}
    end
  end

  def execute_operation("website_health.resume_monitor_operations", %Instance{} = instance, %{
        "monitor_id" => monitor_id
      }) do
    with {:ok, _monitor} <- Monitors.get(monitor_id, instance.id) do
      ScheduledOperations.resume(monitor_id)
      {:ok, %{"resumed" => true}}
    end
  end

  def execute_operation("website_health.get_health_issues", %Instance{} = instance, %{
        "monitor_id" => monitor_id
      }) do
    with {:ok, _monitor} <- Monitors.get(monitor_id, instance.id) do
      issues =
        HealthIssues.list_open_for_monitor(monitor_id)
        |> Enum.map(fn issue ->
          %{
            "id" => issue.id,
            "fingerprint" => issue.fingerprint,
            "category" => to_string(issue.category),
            "severity" => to_string(issue.severity),
            "status" => to_string(issue.status),
            "first_observed_at" => issue.first_observed_at,
            "last_failed_at" => issue.last_failed_at
          }
        end)

      {:ok, %{"issues" => issues}}
    end
  end

  def execute_operation(
        "website_health.accept_content_change",
        %Instance{} = instance,
        %{
          "page_id" => page_id,
          "check_type" => check_type,
          "check_result_id" => check_result_id
        } = params
      ) do
    selector = Map.get(params, "selector")

    with {:ok, check_result} <- Pages.get_check_result(check_result_id, page_id, instance.id),
         {:ok, baseline} <-
           build_baseline_from_check_result(check_type, selector, check_result, instance) do
      case Pages.set_content_baselines(page_id, instance.id, [baseline]) do
        {:ok, _} -> {:ok, %{"updated" => true}}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  def execute_operation(_op, _instance, _input), do: {:error, :unsupported_operation}

  # --- Slot deactivation helpers ---

  @doc false
  def build_baseline_from_check_result(check_type, selector, check_result, instance) do
    evidence = check_result.evidence || %{}
    assertion_results = Map.get(evidence, "assertion_results") || []

    result =
      Enum.find(assertion_results, fn r ->
        r["type"] == check_type and r["selector"] == selector
      end)

    case {check_type, result} do
      {_, nil} ->
        {:error, :evidence_not_found}

      {"visual_regression", r} ->
        current_hash = r["current_hash"]
        artifacts = Map.get(evidence, "artifacts") || %{}
        screenshot_id = get_in(artifacts, ["screenshot", "id"])

        cond do
          is_nil(current_hash) ->
            {:error, :missing_hash}

          is_nil(screenshot_id) ->
            # Visual regression baseline requires a screenshot artifact — accepting
            # a hash-only baseline would allow attaching an arbitrary hash with no
            # corresponding verified image.
            {:error, :screenshot_artifact_required}

          true ->
            case Runtime.get_artifact(instance.actor_id, instance.id, screenshot_id) do
              {:ok, %{sha256: sha256}} when "sha256:" <> sha256 == current_hash ->
                {:ok,
                 %{
                   type: check_type,
                   baseline_hash: current_hash,
                   baseline_artifact_id: screenshot_id
                 }}

              {:ok, _} ->
                {:error, :screenshot_hash_mismatch}

              {:error, _} ->
                {:error, :screenshot_artifact_unavailable}
            end
        end

      {t, r} when t in ["link_set_changed", "content_hash", "content_region"] ->
        current_hash = r["current_hash"]

        if current_hash do
          baseline = %{type: check_type, baseline_hash: current_hash}
          baseline = if selector, do: Map.put(baseline, :selector, selector), else: baseline
          {:ok, baseline}
        else
          {:error, :missing_hash}
        end

      _ ->
        {:error, :unsupported_check_type}
    end
  end

  @doc false
  def valid_base_url?(url) do
    case URI.parse(url) do
      %URI{scheme: scheme, host: host}
      when scheme in ["http", "https"] and is_binary(host) and host != "" ->
        true

      _ ->
        false
    end
  end

  defp deactivate_page_slots(page_id) do
    HealthSlots.active_for_page(page_id)
    |> Enum.each(fn slot ->
      HealthIssues.close_for_slot(slot.id, "page_removed")
      HealthSlots.deactivate(slot.id, "configuration_removed")
    end)
  end

  defp deactivate_monitor_slots(monitor_id) do
    HealthSlots.active_for_monitor(monitor_id)
    |> Enum.each(fn slot ->
      HealthIssues.close_for_slot(slot.id, "monitor_deleted")
      HealthSlots.deactivate(slot.id, "monitor_deleted")
    end)
  end
end
