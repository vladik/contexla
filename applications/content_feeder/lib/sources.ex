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

  def touch_source(%Source{} = source, entry_count) do
    source
    |> Source.status_changeset(%{last_fetched_at: DateTime.utc_now(:second), entry_count: entry_count})
    |> Runtime.repo!().update()
  end

  # ── Entries ────────────────────────────────────────────────────────────

  def list_entries(source_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)

    Entry
    |> where(source_id: ^source_id)
    |> order_by([e], desc: e.fetched_at)
    |> limit(^limit)
    |> Runtime.repo!().all()
  end

  def existing_identity_keys(source_id, keys) do
    Entry
    |> where(source_id: ^source_id, identity_key: ^keys)
    |> select([e], e.identity_key)
    |> Runtime.repo!().all()
    |> MapSet.new()
  end

  def insert_entries(source_id, entries) when is_list(entries) do
    now = DateTime.utc_now(:second)

    changesets =
      Enum.map(entries, fn attrs ->
        %Entry{}
        |> Entry.create_changeset(Map.merge(attrs, %{"source_id" => source_id, "fetched_at" => now}))
      end)

    valid = Enum.filter(changesets, & &1.valid?)

    Enum.reduce(valid, {0, []}, fn cs, {count, acc} ->
      case Runtime.repo!().insert(cs, on_conflict: :nothing, conflict_target: [:source_id, :identity_key]) do
        {:ok, entry} -> {count + 1, [entry | acc]}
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
