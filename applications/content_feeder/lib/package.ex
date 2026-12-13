defmodule Contexla.Applications.ContentFeeder.Package do
  @moduledoc "Content Feeder Application package."
  @behaviour Contexla.Applications.Sdk.Application
  use Contexla.Applications.Sdk.Manifest

  alias Contexla.Applications.Sdk.{Instance, Runtime}
  alias Contexla.Applications.ContentFeeder.{Sources, Fetcher}
  alias Contexla.Applications.ContentFeeder.Workers.{FetchWorker, SchedulerWorker}

  @scheduler_cron "* * * * *"
  @scheduler_operation "feeder.schedule.check"

  @impl true
  def validate_instance_config(%{"purpose" => purpose} = config)
      when is_binary(purpose) and purpose != "",
      do: {:ok, config}

  def validate_instance_config(_config), do: {:error, {:invalid_config, "purpose is required"}}

  @impl true
  def migrate_install(repo) do
    Ecto.Adapters.SQL.query!(repo, "CREATE SCHEMA IF NOT EXISTS content_feeder", [])

    migrations_path =
      :content_feeder
      |> :code.priv_dir()
      |> to_string()
      |> Path.join("repo/migrations")

    Ecto.Migrator.run(repo, migrations_path, :up,
      all: true,
      prefix: "content_feeder",
      log: false
    )

    :ok
  rescue
    _error -> {:error, :migration_failed}
  end

  @impl true
  def execute_operation(
        @scheduler_operation,
        %Instance{id: instance_id},
        _input
      ) do
    Runtime.enqueue(SchedulerWorker, %{"instance_id" => instance_id})
  end

  def execute_operation(
        "feeder.source.fetch",
        %Instance{id: instance_id, actor_id: actor_id},
        %{"source_id" => source_id}
      ) do
    source = Sources.get_source!(source_id)
    ensure_scheduler_schedule(actor_id, instance_id)
    FetchWorker.enqueue(source, instance_id)
  end

  def execute_operation(
        "feeder.source.pause",
        %Instance{},
        %{"source_id" => source_id}
      ) do
    source_id |> Sources.get_source!() |> Sources.pause_source()
  end

  def execute_operation(
        "feeder.source.resume",
        %Instance{},
        %{"source_id" => source_id}
      ) do
    source_id |> Sources.get_source!() |> Sources.resume_source()
  end

  def execute_operation(
        "feeder.source.preview",
        %Instance{},
        %{"source_id" => source_id}
      ) do
    source = Sources.get_source!(source_id)

    case Fetcher.fetch(source) do
      {:ok, entries} -> {:ok, %{entries: Enum.take(entries, 10), total: length(entries)}}
      {:error, reason} -> {:error, reason}
    end
  end

  def execute_operation(_operation, %Instance{}, _input),
    do: {:error, :unsupported_operation}

  defp ensure_scheduler_schedule(actor_id, instance_id) do
    existing = Runtime.list_schedules(instance_id, instance_id)

    if Enum.empty?(existing) do
      Runtime.create_schedule(actor_id, instance_id, %{
        operation_id: @scheduler_operation,
        cron_expression: @scheduler_cron,
        resource_id: instance_id
      })
    end

    :ok
  end
end
