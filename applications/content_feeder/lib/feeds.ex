defmodule Contexla.Applications.ContentFeeder.Feeds do
  @moduledoc "Domain operations for feeds, items, and runs."

  import Ecto.Query
  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.ContentFeeder.{Feed, FeedItem, Run}

  # ── Feeds ──────────────────────────────────────────────────────────────

  def list_feeds(instance_id) do
    Feed
    |> where(application_instance_id: ^instance_id)
    |> order_by([f], f.name)
    |> Runtime.repo!().all()
  end

  def get_feed!(id), do: Runtime.repo!().get!(Feed, id)

  def create_feed(instance_id, attrs) do
    %Feed{}
    |> Feed.create_changeset(Map.put(attrs, "application_instance_id", instance_id))
    |> Runtime.repo!().insert()
  end

  def pause_feed(%Feed{} = feed) do
    feed
    |> Feed.status_changeset(%{status: :paused})
    |> Runtime.repo!().update()
  end

  def resume_feed(%Feed{} = feed) do
    feed
    |> Feed.status_changeset(%{status: :active})
    |> Runtime.repo!().update()
  end

  def touch_feed(%Feed{} = feed, item_count) do
    feed
    |> Feed.status_changeset(%{last_fetched_at: DateTime.utc_now(:second), item_count: item_count})
    |> Runtime.repo!().update()
  end

  # ── Feed Items ─────────────────────────────────────────────────────────

  def list_items(feed_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)

    FeedItem
    |> where(feed_id: ^feed_id)
    |> order_by([i], desc: i.fetched_at)
    |> limit(^limit)
    |> Runtime.repo!().all()
  end

  def existing_identity_keys(feed_id, keys) do
    FeedItem
    |> where(feed_id: ^feed_id, identity_key: ^keys)
    |> select([i], i.identity_key)
    |> Runtime.repo!().all()
    |> MapSet.new()
  end

  def insert_items(feed_id, items) when is_list(items) do
    now = DateTime.utc_now(:second)

    changesets =
      Enum.map(items, fn attrs ->
        %FeedItem{}
        |> FeedItem.create_changeset(Map.merge(attrs, %{"feed_id" => feed_id, "fetched_at" => now}))
      end)

    valid = Enum.filter(changesets, & &1.valid?)

    Enum.reduce(valid, {0, []}, fn cs, {count, acc} ->
      case Runtime.repo!().insert(cs, on_conflict: :nothing, conflict_target: [:feed_id, :identity_key]) do
        {:ok, item} -> {count + 1, [item | acc]}
        {:error, _} -> {count, acc}
      end
    end)
  end

  # ── Runs ───────────────────────────────────────────────────────────────

  def create_run(feed_id, instance_id, user_id) do
    %Run{}
    |> Run.create_changeset(%{
      feed_id: feed_id,
      application_instance_id: instance_id,
      initiated_by_user_id: user_id,
      status: :running,
      started_at: DateTime.utc_now(:second)
    })
    |> Runtime.repo!().insert()
  end

  def complete_run(%Run{} = run, result) do
    run
    |> Run.complete_changeset(Map.merge(result, %{completed_at: DateTime.utc_now(:second)}))
    |> Runtime.repo!().update()
  end

  def list_runs(feed_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 20)

    Run
    |> where(feed_id: ^feed_id)
    |> order_by([r], desc: r.inserted_at)
    |> limit(^limit)
    |> Runtime.repo!().all()
  end

  def recent_runs(instance_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 10)

    Run
    |> where(application_instance_id: ^instance_id)
    |> order_by([r], desc: r.inserted_at)
    |> limit(^limit)
    |> Runtime.repo!().all()
  end
end
