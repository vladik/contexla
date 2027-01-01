defmodule Contexla.Applications.ContentFeeder.Package do
  @moduledoc "Content Feeder Application package."
  @behaviour Contexla.Applications.Sdk.Application
  use Contexla.Applications.Sdk.Manifest

  alias Contexla.Applications.Sdk.{Instance, Runtime}
  alias Contexla.Applications.ContentFeeder.{Feeds, Fetcher}

  alias Contexla.Applications.ContentFeeder.Workers.{
    FetchWorker,
    SchedulerWorker,
    WebhookWorker,
    DeliveryWorker
  }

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
  def execute_operation(@scheduler_operation, %Instance{id: instance_id}, _input) do
    Runtime.enqueue(SchedulerWorker, %{"instance_id" => instance_id})
  end

  def execute_operation(
        "feeder.feed.fetch",
        %Instance{id: instance_id, actor_id: actor_id},
        %{"feed_id" => feed_id}
      ) do
    with {:ok, feed} <- Feeds.get_feed(feed_id) do
      ensure_scheduler_schedule(actor_id, instance_id)
      FetchWorker.enqueue(feed, instance_id)
    end
  end

  def execute_operation(
        "feeder.feed.pause",
        %Instance{},
        %{"feed_id" => feed_id}
      ) do
    with {:ok, feed} <- Feeds.get_feed(feed_id) do
      Feeds.pause_feed(feed)
    end
  end

  def execute_operation(
        "feeder.feed.resume",
        %Instance{},
        %{"feed_id" => feed_id}
      ) do
    with {:ok, feed} <- Feeds.get_feed(feed_id) do
      Feeds.resume_feed(feed)
    end
  end

  def execute_operation(
        "feeder.feed.preview",
        %Instance{},
        %{"feed_id" => feed_id}
      ) do
    with {:ok, feed} <- Feeds.get_feed(feed_id) do
      case Fetcher.fetch(feed) do
        {:ok, entries} -> {:ok, %{entries: Enum.take(entries, 10), total: length(entries)}}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  # Called by the platform when an HTTP connection associated with a webhook
  # Feed receives an inbound request. Routes the payload to WebhookWorker.
  def execute_operation(
        "feeder.feed.receive",
        %Instance{id: instance_id, actor_id: actor_id},
        %{"connection_id" => connection_id, "payload" => payload}
      ) do
    case Feeds.get_feed_by_connection(instance_id, connection_id) do
      nil -> {:error, :no_feed_for_connection}
      feed -> WebhookWorker.enqueue(feed, payload, instance_id, actor_id)
    end
  end

  # Approve a pending_review entry: mark :pending and enqueue delivery.
  def execute_operation(
        "feeder.entry.approve",
        %Instance{id: instance_id, actor_id: actor_id},
        %{"entry_id" => entry_id}
      ) do
    with {:ok, entry} <- Feeds.get_entry(entry_id),
         {:ok, approved} <- Feeds.mark_entry_pending(entry),
         {:ok, feed} <- Feeds.get_feed(entry.feed_id) do
      DeliveryWorker.enqueue(approved, feed, instance_id, actor_id)

      Task.start(fn ->
        Runtime.record_audit_event(actor_id, instance_id, %{
          action: "feeder.entry.approved",
          resource_type: "entry",
          resource_id: entry_id,
          metadata: %{feed_id: feed.id}
        })
      end)

      :ok
    end
  end

  # Reject a pending_review entry: mark :skipped, no delivery.
  def execute_operation(
        "feeder.entry.reject",
        %Instance{id: instance_id, actor_id: actor_id},
        %{"entry_id" => entry_id}
      ) do
    with {:ok, entry} <- Feeds.get_entry(entry_id),
         {:ok, _} <- Feeds.mark_entry_skipped(entry) do
      Task.start(fn ->
        Runtime.record_audit_event(actor_id, instance_id, %{
          action: "feeder.entry.rejected",
          resource_type: "entry",
          resource_id: entry_id,
          metadata: %{feed_id: entry.feed_id}
        })
      end)

      :ok
    end
  end

  def execute_operation("feeder.get_status", %Instance{id: instance_id}, _input) do
    counts = Feeds.feed_counts_by_status(instance_id)

    recent_runs =
      instance_id
      |> Feeds.recent_runs(limit: 5)
      |> Enum.map(fn run ->
        %{
          "id" => run.id,
          "feed_id" => run.feed_id,
          "status" => to_string(run.status),
          "entries_new" => run.entries_new,
          "completed_at" => run.completed_at
        }
      end)

    {:ok,
     %{
       "instance_id" => instance_id,
       "feed_count" => counts |> Map.values() |> Enum.sum(),
       "active_feed_count" => Map.get(counts, :active, 0),
       "paused_feed_count" => Map.get(counts, :paused, 0),
       "recent_runs" => recent_runs
     }}
  end

  def execute_operation(_operation, %Instance{}, _input),
    do: {:error, :unsupported_operation}

  def ensure_scheduler_schedule(actor_id, instance_id) do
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
