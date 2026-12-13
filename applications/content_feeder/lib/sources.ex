defmodule Contexla.Applications.ContentFeeder.Sources do
  @moduledoc "Domain operations for sources, entries, and runs."

  import Ecto.Query
  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.ContentFeeder.{Source, Entry, Run}

  # ── Sources ────────────────────────────────────────────────────────────

  def list_sources(instance_id) do
    Source
    |> where(application_instance_id: ^instance_id)
    |> order_by([s], s.name)
    |> Runtime.repo!().all()
  end

  def get_source!(id), do: Runtime.repo!().get!(Source, id)

  def get_source_by_connection(instance_id, connection_id) do
    Source
    |> where(application_instance_id: ^instance_id, source_connection_id: ^connection_id)
    |> limit(1)
    |> Runtime.repo!().one()
  end

  def create_source(instance_id, attrs) do
    %Source{}
    |> Source.create_changeset(Map.put(attrs, "application_instance_id", instance_id))
    |> Runtime.repo!().insert()
  end

  def update_source(%Source{} = source, attrs) do
    source
    |> Source.update_changeset(attrs)
    |> Runtime.repo!().update()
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

  def touch_source(%Source{} = source, entry_count) do
    source
    |> Source.status_changeset(%{last_fetched_at: DateTime.utc_now(:second), entry_count: entry_count})
    |> Runtime.repo!().update()
  end

  # ── Entries ────────────────────────────────────────────────────────────

  def get_entry!(id), do: Runtime.repo!().get!(Entry, id)

  def list_entries(source_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)

    Entry
    |> where(source_id: ^source_id)
    |> order_by([e], desc: e.fetched_at)
    |> limit(^limit)
    |> Runtime.repo!().all()
  end

  def list_pending_review_entries(source_id) do
    Entry
    |> where(source_id: ^source_id, status: :pending_review)
    |> order_by([e], asc: e.fetched_at)
    |> Runtime.repo!().all()
  end

  def delivery_summary(source_id) do
    Entry
    |> where(source_id: ^source_id)
    |> group_by([e], e.status)
    |> select([e], {e.status, count(e.id)})
    |> Runtime.repo!().all()
    |> Map.new()
  end

  @doc """
  Returns delivery status counts grouped by run_id.

  Returns `%{run_id => %{delivered: N, pending: M, ...}}`.
  Only counts entries that are linked to one of the given run IDs.
  """
  def delivery_summaries_for_runs([]), do: %{}

  def delivery_summaries_for_runs(run_ids) when is_list(run_ids) do
    Entry
    |> where([e], e.run_id in ^run_ids)
    |> group_by([e], [e.run_id, e.status])
    |> select([e], {e.run_id, e.status, count(e.id)})
    |> Runtime.repo!().all()
    |> Enum.group_by(&elem(&1, 0), fn {_, status, count} -> {status, count} end)
    |> Map.new(fn {run_id, pairs} -> {run_id, Map.new(pairs)} end)
  end

  def existing_identity_keys(source_id, keys) do
    Entry
    |> where(source_id: ^source_id, identity_key: ^keys)
    |> select([e], e.identity_key)
    |> Runtime.repo!().all()
    |> MapSet.new()
  end

  @doc """
  Inserts entries, skipping conflicts. Status defaults to :pending unless
  `"status"` is set in an entry's attrs map (used for pending_review).
  Pass `run_id` to link entries to the Run that produced them.

  Returns `{count, entries}` where `entries` contains only newly inserted rows.
  """
  def insert_entries(source_id, entries, run_id \\ nil) when is_list(entries) do
    now = DateTime.utc_now(:second)

    changesets =
      Enum.map(entries, fn attrs ->
        %Entry{}
        |> Entry.create_changeset(
          Map.merge(attrs, %{"source_id" => source_id, "run_id" => run_id, "fetched_at" => now})
        )
      end)

    valid = Enum.filter(changesets, & &1.valid?)

    Enum.reduce(valid, {0, []}, fn cs, {count, acc} ->
      case Runtime.repo!().insert(cs, on_conflict: :nothing, conflict_target: [:source_id, :identity_key]) do
        {:ok, %Entry{id: nil}} -> {count, acc}
        {:ok, entry} -> {count + 1, [entry | acc]}
        {:error, _} -> {count, acc}
      end
    end)
  end

  def count_entries(source_id) do
    Entry
    |> where(source_id: ^source_id)
    |> select([e], count(e.id))
    |> Runtime.repo!().one()
  end

  def mark_entry_delivered(%Entry{} = entry) do
    entry
    |> Entry.delivery_changeset(%{status: :delivered, delivered_at: DateTime.utc_now(:second)})
    |> Runtime.repo!().update()
  end

  def mark_entry_failed(%Entry{} = entry) do
    entry
    |> Entry.delivery_changeset(%{status: :failed})
    |> Runtime.repo!().update()
  end

  def mark_entry_pending(%Entry{} = entry) do
    entry
    |> Entry.delivery_changeset(%{status: :pending})
    |> Runtime.repo!().update()
  end

  def mark_entry_skipped(%Entry{} = entry) do
    entry
    |> Entry.delivery_changeset(%{status: :skipped})
    |> Runtime.repo!().update()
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
    |> preload(:source)
    |> Runtime.repo!().all()
  end
end
