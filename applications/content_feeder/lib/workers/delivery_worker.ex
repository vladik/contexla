defmodule Contexla.Applications.ContentFeeder.Workers.DeliveryWorker do
  @moduledoc """
  Delivery phase: writes one Entry to its Feed's destination connection.

  Oban handles retries (max 5). Entry status stays :pending during retries and
  is only set to :failed when all attempts are exhausted. On success: :delivered.

  When `feed.content_selectors` is a non-empty map, delivery is split into two
  phases using the platform's html_parser tool:

  1. Phase 1 (no `enrich_invocation_id` in args): requests html_parser `extract`
     operation for the entry URL with the feed's selector map, stores the
     invocation ID in args, reschedules.
  2. Phase 2 (`enrich_invocation_id` present): polls the invocation; on success,
     merges all extracted keys into `entry.raw` and proceeds to deliver.

  Selector results land in `entry.raw` under their user-defined label keys.
  Use field mappings to promote any of them to top-level delivery fields.

  If enrichment fails or times out, delivery proceeds with the original content.
  """

  use Oban.Worker,
    queue: :content_feeder_delivery,
    max_attempts: 5,
    unique: [
      fields: [:args, :worker],
      states: [:available, :scheduled, :executing],
      period: :infinity
    ]

  require Logger

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.ContentFeeder.{Feed, Feeds, FieldMapper}

  @html_parser_tool_id "com.contexla.tool.html-parser"
  @html_parser_version "0.1.0"

  # ── Phase 1: enrich (or skip enrichment and deliver directly) ──────────

  @impl Oban.Worker
  def perform(%Oban.Job{
        attempt: attempt,
        max_attempts: max_attempts,
        args: %{"entry_id" => entry_id, "feed_id" => feed_id, "instance_id" => instance_id} = args
      })
      when not is_map_key(args, "enrich_invocation_id") do
    user_id = Map.get(args, "user_id")
    entry = Feeds.get_entry!(entry_id)

    if entry.status in [:delivered, :skipped] do
      :ok
    else
      feed = Feeds.get_feed!(feed_id)

      selectors = feed.content_selectors || %{}

      if map_size(selectors) > 0 && entry.url do
        request_enrichment(entry, feed, args, instance_id, user_id, attempt, max_attempts)
      else
        do_deliver(entry, feed, instance_id, user_id, attempt, max_attempts)
      end
    end
  end

  # ── Phase 2: poll enrichment result then deliver ───────────────────────

  def perform(%Oban.Job{
        attempt: attempt,
        max_attempts: max_attempts,
        args:
          %{
            "entry_id" => entry_id,
            "feed_id" => feed_id,
            "instance_id" => instance_id,
            "enrich_invocation_id" => inv_id
          } = args
      }) do
    user_id = Map.get(args, "user_id")
    entry = Feeds.get_entry!(entry_id)

    if entry.status in [:delivered, :skipped] do
      :ok
    else
      feed = Feeds.get_feed!(feed_id)
      actor_id = user_id || "system"

      case Runtime.get_tool_invocation(actor_id, instance_id, inv_id) do
        {:ok, %{status: :succeeded, output: output}} ->
          enriched = %{entry | raw: Map.merge(entry.raw || %{}, output)}
          do_deliver(enriched, feed, instance_id, user_id, attempt, max_attempts)

        {:ok, %{status: status}} when status in [:failed, :timed_out, :cancelled] ->
          do_deliver(entry, feed, instance_id, user_id, attempt, max_attempts)

        {:ok, _pending_or_running} ->
          Runtime.enqueue(__MODULE__, args, schedule_in: 5)
          :ok

        {:error, _} ->
          do_deliver(entry, feed, instance_id, user_id, attempt, max_attempts)
      end
    end
  end

  def enqueue(entry, %Feed{} = feed, instance_id, user_id \\ nil) do
    Runtime.enqueue(__MODULE__, %{
      "entry_id" => entry.id,
      "feed_id" => feed.id,
      "instance_id" => instance_id,
      "user_id" => user_id
    })
  end

  # ── Private ────────────────────────────────────────────────────────────

  defp request_enrichment(entry, feed, args, instance_id, user_id, attempt, max_attempts) do
    actor_id = user_id || "system"

    case Runtime.request_tool(actor_id, instance_id, @html_parser_tool_id, @html_parser_version, %{
           "operation" => "extract",
           "url" => entry.url,
           "selectors" => feed.content_selectors
         }) do
      {:ok, inv} ->
        Runtime.enqueue(__MODULE__, Map.put(args, "enrich_invocation_id", inv.id), schedule_in: 5)
        :ok

      {:error, _} ->
        feed = Feeds.get_feed!(args["feed_id"])
        do_deliver(entry, feed, instance_id, user_id, attempt, max_attempts)
    end
  end

  defp do_deliver(entry, feed, instance_id, user_id, attempt, max_attempts) do
    case deliver(entry, feed, instance_id, user_id) do
      :ok ->
        Runtime.broadcast("content_feeder:#{instance_id}", {:entry_updated, entry.id})
        :ok

      {:error, reason} when attempt >= max_attempts ->
        Feeds.mark_entry_failed(entry)
        Runtime.broadcast("content_feeder:#{instance_id}", {:entry_updated, entry.id})

        Runtime.notify(
          feed.notification_group_id,
          "Entry delivery failed",
          "Entry \"#{entry.title || entry.identity_key}\" from \"#{feed.name}\" could not be delivered after #{max_attempts} attempts.",
          %{feed_id: feed.id, entry_id: entry.id}
        )

        if user_id do
          Task.start(fn ->
            Runtime.record_audit_event(user_id, instance_id, %{
              action: "feeder.entry.failed",
              resource_type: "entry",
              resource_id: entry.id,
              metadata: %{feed_id: feed.id, reason: inspect(reason)}
            })
          end)
        end

        {:error, reason}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp deliver(_entry, %Feed{destination_connection_id: nil}, _instance_id, _user_id) do
    # No destination configured — leave entry at :pending.
    :ok
  end

  defp deliver(entry, %Feed{destination_connection_id: conn_id} = feed, instance_id, user_id) do
    path = feed.destination_path || "/entries"

    case Runtime.gateway_write(conn_id, path, %{method: :post, payload: entry_payload(entry, feed)}) do
      {:ok, _} ->
        Feeds.mark_entry_delivered(entry)

        if user_id do
          Task.start(fn ->
            Runtime.record_audit_event(user_id, instance_id, %{
              action: "feeder.entry.delivered",
              resource_type: "entry",
              resource_id: entry.id,
              metadata: %{feed_id: feed.id}
            })
          end)
        end

        :ok

      {:error, reason} ->
        Logger.warning("DeliveryWorker failed for entry #{entry.id}: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp entry_payload(entry, feed) do
    base = %{
      "identity_key" => entry.identity_key,
      "title" => entry.title,
      "url" => entry.url,
      "author" => entry.author,
      "summary" => entry.summary,
      "published_at" => entry.published_at && DateTime.to_iso8601(entry.published_at),
      "raw" => entry.raw,
      "feed_id" => feed.id,
      "feed_name" => feed.name
    }

    FieldMapper.apply(feed.field_mappings, base)
    |> Map.merge(%{"feed_id" => feed.id, "feed_name" => feed.name})
  end
end
