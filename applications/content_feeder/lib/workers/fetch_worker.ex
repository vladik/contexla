defmodule Contexla.Applications.ContentFeeder.Workers.FetchWorker do
  @moduledoc """
  Fetches a Feed, deduplicates items, stores new ones, and updates run history.

  Args: feed_id, instance_id, user_id (optional).
  """

  use Oban.Worker,
    queue: :content_feeder_default,
    max_attempts: 3,
    unique: [
      fields: [:args, :worker],
      states: [:available, :scheduled, :executing],
      period: :infinity
    ]

  require Logger

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.ContentFeeder.{Feed, Feeds}
  alias Contexla.Applications.ContentFeeder.Fetcher

  @impl Oban.Worker
  def perform(%Oban.Job{
        args: %{"feed_id" => feed_id, "instance_id" => instance_id} = args
      }) do
    user_id = Map.get(args, "user_id")
    feed = Feeds.get_feed!(feed_id)

    if feed.status == :paused do
      Logger.info("Skipping paused feed #{feed_id}")
      :ok
    else
      run_fetch(feed, instance_id, user_id)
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
    {:ok, run} = Feeds.create_run(feed.id, instance_id, user_id)

    case Fetcher.fetch(feed) do
      {:ok, raw_items} ->
        keys = Enum.map(raw_items, & &1["identity_key"])
        existing = Feeds.existing_identity_keys(feed.id, keys)

        new_items = Enum.reject(raw_items, fn item -> MapSet.member?(existing, item["identity_key"]) end)
        skipped = length(raw_items) - length(new_items)

        {inserted_count, _} = Feeds.insert_items(feed.id, new_items)

        total_count = count_feed_items(feed.id)
        Feeds.touch_feed(feed, total_count)

        Feeds.complete_run(run, %{
          status: :succeeded,
          items_fetched: length(raw_items),
          items_new: inserted_count,
          items_skipped: skipped
        })

        Runtime.record_audit_event(user_id || "system", instance_id, %{
          action: "feeder.feed.fetched",
          resource_type: "feed",
          resource_id: feed.id,
          metadata: %{items_fetched: length(raw_items), items_new: inserted_count}
        })

        :ok

      {:error, reason} ->
        Feeds.complete_run(run, %{
          status: :failed,
          error: %{reason: inspect(reason)}
        })

        Runtime.notify(nil, "Feed fetch failed", "Feed \"#{feed.name}\" failed: #{inspect(reason)}", %{
          feed_id: feed.id
        })

        {:error, reason}
    end
  end

  defp count_feed_items(feed_id) do
    import Ecto.Query
    alias Contexla.Applications.ContentFeeder.FeedItem

    FeedItem
    |> where(feed_id: ^feed_id)
    |> select([i], count(i.id))
    |> Runtime.repo!().one()
  end
end
