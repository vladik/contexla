defmodule Contexla.Applications.ContentFeeder.Workers.WebhookWorker do
  @moduledoc """
  Processes an inbound webhook payload for a webhook-type Feed.

  Triggered by the platform when an HTTP connector receives a request on a
  connection associated with a webhook Feed. Normalizes the payload,
  deduplicates, inserts new entries linked to the Run, and fans out to
  DeliveryWorker — the same pipeline as FetchWorker but push-driven.

  Notifications fire only on the final attempt.
  """

  use Contexla.Applications.Sdk.Worker,
    queue: :content_feeder_default,
    max_attempts: 3

  require Logger

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.ContentFeeder.{Feed, Feeds, Fetcher, ContentFilter}
  alias Contexla.Applications.ContentFeeder.Workers.DeliveryWorker

  @impl Oban.Worker
  def perform(%Oban.Job{
        attempt: attempt,
        max_attempts: max_attempts,
        args:
          %{
            "feed_id" => feed_id,
            "instance_id" => instance_id,
            "payload" => payload
          } = args
      }) do
    user_id = Map.get(args, "user_id")
    feed = Feeds.get_feed!(feed_id)

    cond do
      feed.status == :paused ->
        Logger.info("Skipping paused webhook feed #{feed_id}")
        :ok

      Runtime.in_maintenance?(instance_id, feed.id) ->
        Logger.info("Skipping webhook feed #{feed_id}: active maintenance window")
        :ok

      true ->
        case process(feed, instance_id, user_id, payload) do
          :ok ->
            :ok

          {:error, reason} when attempt >= max_attempts ->
            Runtime.notify(
              feed.notification_group_id,
              "Webhook processing failed",
              "\"#{feed.name}\" could not process incoming webhook: #{inspect(reason)}. All retry attempts exhausted.",
              %{feed_id: feed.id}
            )

            {:error, reason}

          {:error, reason} ->
            {:error, reason}
        end
    end
  end

  def enqueue(%Feed{} = feed, payload, instance_id, user_id \\ nil) do
    Runtime.enqueue(__MODULE__, %{
      "feed_id" => feed.id,
      "instance_id" => instance_id,
      "user_id" => user_id,
      "payload" => payload
    })
  end

  defp process(feed, instance_id, user_id, payload) do
    {:ok, run} = Feeds.create_run(feed.id, instance_id, user_id)

    case Fetcher.parse_body(:json, payload) do
      {:ok, raw_entries} ->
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
        :ok

      {:error, reason} ->
        Feeds.complete_run(run, %{status: :failed, error: %{reason: inspect(reason)}})
        {:error, reason}
    end
  end
end
