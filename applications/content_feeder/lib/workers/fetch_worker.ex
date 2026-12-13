defmodule Contexla.Applications.ContentFeeder.Workers.FetchWorker do
  @moduledoc """
  Fetches a Source, deduplicates entries, stores new ones, and updates run history.

  Args: source_id, instance_id, user_id (optional).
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
  alias Contexla.Applications.ContentFeeder.{Source, Sources, Entry}
  alias Contexla.Applications.ContentFeeder.Fetcher

  @impl Oban.Worker
  def perform(%Oban.Job{
        args: %{"source_id" => source_id, "instance_id" => instance_id} = args
      }) do
    user_id = Map.get(args, "user_id")
    source = Sources.get_source!(source_id)

    if source.status == :paused do
      Logger.info("Skipping paused source #{source_id}")
      :ok
    else
      run_fetch(source, instance_id, user_id)
    end
  end

  def enqueue(%Source{} = source, instance_id, user_id \\ nil) do
    Runtime.enqueue(__MODULE__, %{
      "source_id" => source.id,
      "instance_id" => instance_id,
      "user_id" => user_id
    })
  end

  defp run_fetch(%Source{} = source, instance_id, user_id) do
    {:ok, run} = Sources.create_run(source.id, instance_id, user_id)

    case Fetcher.fetch(source) do
      {:ok, raw_entries} ->
        keys = Enum.map(raw_entries, & &1["identity_key"])
        existing = Sources.existing_identity_keys(source.id, keys)

        new_entries = Enum.reject(raw_entries, fn e -> MapSet.member?(existing, e["identity_key"]) end)
        skipped = length(raw_entries) - length(new_entries)

        {inserted_count, _} = Sources.insert_entries(source.id, new_entries)

        total_count = count_entries(source.id)
        Sources.touch_source(source, total_count)

        Sources.complete_run(run, %{
          status: :succeeded,
          entries_fetched: length(raw_entries),
          entries_new: inserted_count,
          entries_skipped: skipped
        })

        Runtime.record_audit_event(user_id || "system", instance_id, %{
          action: "feeder.source.fetched",
          resource_type: "source",
          resource_id: source.id,
          metadata: %{entries_fetched: length(raw_entries), entries_new: inserted_count}
        })

        :ok

      {:error, reason} ->
        Sources.complete_run(run, %{
          status: :failed,
          error: %{reason: inspect(reason)}
        })

        Runtime.notify(nil, "Source fetch failed", "Source \"#{source.name}\" failed: #{inspect(reason)}", %{
          source_id: source.id
        })

        {:error, reason}
    end
  end

  defp count_entries(source_id) do
    import Ecto.Query

    Entry
    |> where(source_id: ^source_id)
    |> select([e], count(e.id))
    |> Runtime.repo!().one()
  end
end
