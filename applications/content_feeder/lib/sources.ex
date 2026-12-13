defmodule Contexla.Applications.ContentFeeder.Sources do
  @moduledoc "Domain operations for sources, items, and runs."

  import Ecto.Query
  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.ContentFeeder.{Source, Item, Run}

  # ── Sources ────────────────────────────────────────────────────────────

  def list_sources(instance_id) do
    Source
    |> where(application_instance_id: ^instance_id)
    |> order_by([s], s.name)
    |> Runtime.repo!().all()
  end

  def get_source!(id), do: Runtime.repo!().get!(Source, id)

  def create_source(instance_id, attrs) do
    %Source{}
    |> Source.create_changeset(Map.put(attrs, "application_instance_id", instance_id))
    |> Runtime.repo!().insert()
  end

  def pause_source(%Source{} = source) do
    source
    |> Source.status_changeset(%{status: :paused})
    |> Runtime.repo!().update()
  end

  def resume_source(%Source{} = source) do
    source
    |> Source.status_changeset(%{status: :active})
    |> Runtime.repo!().update()
  end

  def touch_source(%Source{} = source, item_count) do
    source
    |> Source.status_changeset(%{last_fetched_at: DateTime.utc_now(:second), item_count: item_count})
    |> Runtime.repo!().update()
  end

  # ── Items ──────────────────────────────────────────────────────────────

  def list_items(source_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)

    Item
    |> where(source_id: ^source_id)
    |> order_by([i], desc: i.fetched_at)
    |> limit(^limit)
    |> Runtime.repo!().all()
  end

  def existing_identity_keys(source_id, keys) do
    Item
    |> where(source_id: ^source_id, identity_key: ^keys)
    |> select([i], i.identity_key)
    |> Runtime.repo!().all()
    |> MapSet.new()
  end

  def insert_items(source_id, items) when is_list(items) do
    now = DateTime.utc_now(:second)

    changesets =
      Enum.map(items, fn attrs ->
        %Item{}
        |> Item.create_changeset(Map.merge(attrs, %{"source_id" => source_id, "fetched_at" => now}))
      end)

    valid = Enum.filter(changesets, & &1.valid?)

    Enum.reduce(valid, {0, []}, fn cs, {count, acc} ->
      case Runtime.repo!().insert(cs, on_conflict: :nothing, conflict_target: [:source_id, :identity_key]) do
        {:ok, item} -> {count + 1, [item | acc]}
        {:error, _} -> {count, acc}
      end
    end)
  end

  # ── Runs ───────────────────────────────────────────────────────────────

  def create_run(source_id, instance_id, user_id) do
    %Run{}
    |> Run.create_changeset(%{
      source_id: source_id,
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

  def list_runs(source_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 20)

    Run
    |> where(source_id: ^source_id)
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
