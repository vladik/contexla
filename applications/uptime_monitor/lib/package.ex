defmodule Contexla.Applications.UptimeMonitor.Package do
  @moduledoc "Uptime Monitor Application package."
  @behaviour Contexla.Applications.Sdk.Application
  use Contexla.Applications.Sdk.Manifest

  alias Contexla.Applications.Sdk.{Instance, Runtime}
  alias Contexla.Applications.UptimeMonitor.Targets

  @impl true
  def validate_instance_config(config) when is_map(config), do: {:ok, config}
  def validate_instance_config(_), do: {:error, {:invalid_config, "config must be a map"}}

  @impl true
  def migrate_install(repo) do
    Ecto.Adapters.SQL.query!(repo, "CREATE SCHEMA IF NOT EXISTS contexla_uptime", [])

    migrations_path =
      :contexla_uptime
      |> :code.priv_dir()
      |> to_string()
      |> Path.join("repo/migrations")

    Ecto.Migrator.run(repo, migrations_path, :up,
      all: true,
      prefix: "contexla_uptime",
      log: false
    )

    :ok
  rescue
    _error -> {:error, :migration_failed}
  end

  @impl true
  def execute_operation("uptime.add_target", %Instance{} = instance, %{
        "name" => name,
        "connection_id" => connection_id,
        "path" => path
      }) do
    case Targets.add(instance.id, %{
           "name" => name,
           "connection_id" => connection_id,
           "path" => path
         }) do
      {:ok, target} -> {:ok, %{"target_id" => target.id, "name" => target.name}}
      {:error, reason} -> {:error, reason}
    end
  end

  def execute_operation("uptime.remove_target", %Instance{} = instance, %{
        "target_id" => target_id
      }) do
    case Targets.remove(target_id, instance.id) do
      {:ok, _} -> {:ok, %{"removed" => true}}
      {:error, reason} -> {:error, reason}
    end
  end

  def execute_operation("uptime.run_check", %Instance{} = instance, _input) do
    targets = Targets.list(instance.id)

    results =
      targets
      |> Task.async_stream(
        fn target ->
          {status, response_time_ms, error} = probe(target, instance)
          Targets.record_check(target.id, instance.id, status, response_time_ms, error)
          %{"target_id" => target.id, "name" => target.name, "status" => to_string(status)}
        end,
        timeout: 35_000,
        on_timeout: :kill_task
      )
      |> Enum.map(fn
        {:ok, result} -> result
        {:exit, _} -> %{"status" => "timeout"}
      end)

    {:ok, %{"checked" => length(targets), "results" => results}}
  end

  def execute_operation("uptime.get_status", %Instance{} = instance, _input) do
    targets = Targets.list(instance.id)
    latest = Targets.latest_results(instance.id)

    statuses =
      Enum.map(targets, fn target ->
        result = Map.get(latest, target.id)

        %{
          "target_id" => target.id,
          "name" => target.name,
          "status" => if(result, do: to_string(result.status), else: "unknown"),
          "response_time_ms" => result && result.response_time_ms,
          "last_checked_at" => result && result.checked_at
        }
      end)

    {:ok, %{"targets" => statuses}}
  end

  def execute_operation(_op, _instance, _input), do: {:error, :unsupported_operation}

  defp probe(target, instance) do
    t0 = System.monotonic_time(:millisecond)

    result = Runtime.connection_read(target.connection_id, target.path, nil, nil, instance.id)

    elapsed = System.monotonic_time(:millisecond) - t0

    case result do
      {:ok, _} ->
        {:up, elapsed, nil}

      {:error, reason} ->
        error_str = if is_binary(reason), do: reason, else: inspect(reason)
        {:down, elapsed, error_str}
    end
  end
end
