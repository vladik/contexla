defmodule Contexla.Applications.ContentFeeder.Workers.FetchWorker do
  @moduledoc """
  Fetch phase: pulls all entries from a Feed, deduplicates, inserts new ones,
  and enqueues a DeliveryWorker for each.

  The Run records fetch-phase metrics only. Per-entry delivery status is tracked
  on the Entry itself by DeliveryWorker.

  When feed.require_approval is true, entries are inserted at :pending_review
  and DeliveryWorker is NOT enqueued — a human must approve each entry first.

  Notifications fire only on the final attempt so users are not spammed during
  retries.
  """

  use Contexla.Applications.Sdk.Worker,
    queue: :content_feeder_default,
    max_attempts: 3,
    unique: [
      fields: [:args, :worker],
      states: [:available, :scheduled, :executing],
      period: :infinity
    ]

  require Logger

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.ContentFeeder.{Feed, Feeds, ContentFilter}
  alias Contexla.Applications.ContentFeeder.Fetcher
  alias Contexla.Applications.ContentFeeder.Workers.DeliveryWorker

  @impl true
  def perform(%Job{
        attempt: attempt,
        max_attempts: max_attempts,
        args: %{"feed_id" => feed_id, "instance_id" => instance_id} = args
      }) do
    user_id = Map.get(args, "user_id")
    feed = Feeds.get_feed!(feed_id)

    if feed.status == :paused do
      Logger.info("Skipping paused feed #{feed_id}")
      :ok
    else
      case run_fetch(feed, instance_id, user_id) do
        :ok ->
          :ok

        {:error, reason} when attempt >= max_attempts ->
          notify_failure(feed, reason)
          {:error, reason}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  def enqueue(%Feed{} = feed, instance_id, user_id \\ nil) do
    Runtime.enqueue(__MODULE__, %{
      "feed_id" => feed.id,
      "instance_id" => instance_id,
      "user_id" => user_id
    })
  end

  defp run_fetch(%Feed{} = feed, instance_id, user_id) do
    if Runtime.in_maintenance?(instance_id, feed.id) do
      Logger.info("Skipping feed #{feed.id}: active maintenance window")
      :ok
    else
      run_fetch_unchecked(feed, instance_id, user_id)
    end
  end

  defp run_fetch_unchecked(%Feed{} = feed, instance_id, user_id) do
    with :ok <- check_connection_health(feed) do
      {:ok, run} = Feeds.create_run(feed.id, instance_id, user_id)

      result =
        try do
          case Fetcher.fetch(feed, user_id, instance_id) do
            {:ok, raw_entries} ->
              complete_fetch(feed, run, raw_entries, instance_id, user_id)

            {:error, reason} ->
              Feeds.complete_run(run, %{status: :failed, error: %{reason: inspect(reason)}})
              Runtime.broadcast("content_feeder:#{instance_id}", {:run_completed, run.id})
              {:error, reason}
          end
        rescue
          e ->
            msg = Exception.format(:error, e, __STACKTRACE__)
            Logger.error("FetchWorker crash for feed #{feed.id}: #{msg}")
            Feeds.complete_run(run, %{status: :failed, error: %{reason: msg}})
            Runtime.broadcast("content_feeder:#{instance_id}", {:run_completed, run.id})
            {:error, msg}
        end

      result
    end
  end

  defp complete_fetch(feed, run, raw_entries, instance_id, user_id) do
    keys = Enum.map(raw_entries, & &1["identity_key"])
    existing = Feeds.existing_identity_keys(feed.id, keys)

    new_raw = Enum.reject(raw_entries, fn e -> MapSet.member?(existing, e["identity_key"]) end)
    new_raw = Enum.filter(new_raw, &ContentFilter.passes?(feed.filter_rules, &1))
    skipped = length(raw_entries) - length(new_raw)

    initial_status = if feed.require_approval, do: "pending_review", else: "pending"
    new_raw = Enum.map(new_raw, &Map.put(&1, "status", initial_status))

    {inserted_count, new_entries} = Feeds.insert_entries(feed.id, new_raw, run.id)

    unless feed.require_approval do
      Enum.each(new_entries, fn entry ->
        DeliveryWorker.enqueue(entry, feed, instance_id, user_id)
      end)
    end

    Feeds.touch_feed(feed, Feeds.count_entries(feed.id))

    Feeds.complete_run(run, %{
      status: :succeeded,
      entries_fetched: length(raw_entries),
      entries_new: inserted_count,
      entries_skipped: skipped
    })

    Runtime.broadcast("content_feeder:#{instance_id}", {:run_completed, run.id})

    if user_id do
      Runtime.record_audit_event(user_id, instance_id, %{
        action: "feeder.feed.fetched",
        resource_type: "feed",
        resource_id: feed.id,
        metadata: %{
          "entries_fetched" => length(raw_entries),
          "entries_new" => inserted_count,
          "entries_skipped" => skipped
        }
      })
    end

    :ok
  end

  defp check_connection_health(%Feed{source_connection_id: nil}), do: :ok

  defp check_connection_health(%Feed{source_connection_id: conn_id} = feed) do
    case Runtime.connection_health(conn_id) do
      {:unavailable, reason} ->
        Logger.warning("Feed #{feed.id} skipped: connection unavailable (#{reason})")
        {:error, {:connection_unavailable, reason}}

      _ ->
        :ok
    end
  end

  defp notify_failure(feed, {:connection_unavailable, reason}) do
    Runtime.notify(
      feed.notification_group_id,
      "Feed unreachable",
      "\"#{feed.name}\" could not be reached: #{reason}. All retry attempts exhausted.",
      %{feed_id: feed.id}
    )
  end

  defp notify_failure(feed, reason) do
    Runtime.notify(
      feed.notification_group_id,
      "Feed fetch failed",
      "\"#{feed.name}\" failed to fetch: #{inspect(reason)}. All retry attempts exhausted.",
      %{feed_id: feed.id}
    )
  end
end
