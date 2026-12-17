defmodule Contexla.Applications.WebsiteHealth.Package do
  @moduledoc "Website Health application package."
  @behaviour Contexla.Applications.Sdk.Application
  use Contexla.Applications.Sdk.Manifest

  alias Contexla.Applications.Sdk.{Instance, Runtime}
  alias Contexla.Applications.WebsiteHealth.Pages
  alias Contexla.Applications.WebsiteHealth.Workers.RunWorker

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

  @impl true
  def execute_operation("website_health.add_page", %Instance{} = instance, params) do
    %{"name" => name, "connection_id" => connection_id, "path" => path} = params
    url = Map.get(params, "url")

    attrs = %{"name" => name, "connection_id" => connection_id, "path" => path, "url" => url}

    case Pages.add(instance.id, attrs) do
      {:ok, page} -> {:ok, %{"page_id" => page.id, "name" => page.name}}
      {:error, reason} -> {:error, reason}
    end
  end

  def execute_operation("website_health.remove_page", %Instance{} = instance, %{
        "page_id" => page_id
      }) do
    case Pages.remove(page_id, instance.id) do
      {:ok, _} -> {:ok, %{"removed" => true}}
      {:error, reason} -> {:error, reason}
    end
  end

  def execute_operation("website_health.propose_checks", %Instance{} = instance, %{"page_id" => page_id}) do
    alias Contexla.Applications.WebsiteHealth.Workers.ProposeChecksWorker

    Runtime.enqueue(ProposeChecksWorker, %{
      "page_id" => page_id,
      "instance_id" => instance.id,
      "actor_id" => instance.actor_id
    })

    {:ok, %{"queued" => true}}
  end

  def execute_operation(
        "website_health.update_check",
        %Instance{} = instance,
        %{"page_id" => page_id} = params
      ) do
    attrs =
      %{}
      |> then(fn a ->
        if Map.has_key?(params, "rules"), do: Map.put(a, "rules", params["rules"]), else: a
      end)
      |> then(fn a ->
        if Map.has_key?(params, "location"),
          do: Map.put(a, "location", params["location"]),
          else: a
      end)

    case Pages.update_check(page_id, instance.id, attrs) do
      {:ok, page} -> {:ok, %{"page_id" => page.id}}
      {:error, reason} -> {:error, reason}
    end
  end

  def execute_operation("website_health.run_checks", %Instance{} = instance, _input) do
    Runtime.enqueue(RunWorker, %{
      "instance_id" => instance.id,
      "actor_id" => instance.actor_id
    })

    {:ok, %{"queued" => true}}
  end

  def execute_operation("website_health.update_config", %Instance{} = instance, attrs) do
    merged = Map.merge(instance.config || %{}, attrs)

    case Runtime.update_instance_config(instance.actor_id, instance.id, merged) do
      {:ok, _} -> {:ok, %{"updated" => true}}
      {:error, reason} -> {:error, reason}
    end
  end

  def execute_operation("website_health.update_schedule", %Instance{} = instance, %{
        "cron_expression" => cron
      }) do
    schedules = Runtime.list_schedules(instance.id, instance.id)

    result =
      case schedules do
        [%{id: schedule_id} | _] ->
          Runtime.update_schedule(instance.actor_id, instance.id, schedule_id, %{
            cron_expression: cron
          })

        [] ->
          Runtime.create_schedule(instance.actor_id, instance.id, %{
            operation_id: "website_health.run_checks",
            cron_expression: cron,
            resource_id: instance.id
          })
      end

    case result do
      {:ok, _} -> {:ok, %{"scheduled" => true}}
      {:error, reason} -> {:error, reason}
    end
  end

  def execute_operation("website_health.delete_schedule", %Instance{} = instance, _input) do
    schedules = Runtime.list_schedules(instance.id, instance.id)

    Enum.each(schedules, fn s ->
      Runtime.delete_schedule(instance.actor_id, instance.id, s.id)
    end)

    {:ok, %{"deleted" => true}}
  end

  def execute_operation("website_health.get_status", %Instance{} = instance, _input) do
    pages = Pages.list(instance.id)
    latest = Pages.latest_results(instance.id)

    statuses =
      Enum.map(pages, fn page ->
        result = Map.get(latest, page.id)

        %{
          "page_id" => page.id,
          "name" => page.name,
          "path" => page.path,
          "status" => if(result, do: to_string(result.status), else: "unknown"),
          "response_time_ms" => result && result.response_time_ms,
          "last_checked_at" => result && result.checked_at
        }
      end)

    {:ok, %{"pages" => statuses}}
  end

  def execute_operation(_op, _instance, _input), do: {:error, :unsupported_operation}
end
