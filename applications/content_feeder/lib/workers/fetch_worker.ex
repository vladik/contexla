defmodule Contexla.Applications.ContentFeeder.Workers.FetchWorker do
  @moduledoc """
  Fetch phase: pulls all entries from a Source, deduplicates, inserts new ones,
  and enqueues a DeliveryWorker for each. Analogous to CourierCMS PlanRunWorker.

  The Run records fetch-phase metrics only. Per-entry delivery status is tracked
  on the Entry itself by DeliveryWorker.

  When source.require_approval is true, entries are inserted at :pending_review
  and DeliveryWorker is NOT enqueued — a human must approve each entry first.

  Notifications fire only on the final attempt so users are not spammed during
  Oban retries.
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
  alias Contexla.Applications.ContentFeeder.{Source, Sources}
  alias Contexla.Applications.ContentFeeder.Fetcher
  alias Contexla.Applications.ContentFeeder.Workers.DeliveryWorker

  @impl Oban.Worker
  def perform(%Oban.Job{
        attempt: attempt,
        max_attempts: max_attempts,
        args: %{"source_id" => source_id, "instance_id" => instance_id} = args
      }) do
    user_id = Map.get(args, "user_id")
    source = Sources.get_source!(source_id)

    if source.status == :paused do
      Logger.info("Skipping paused source #{source_id}")
      :ok
    else
      case run_fetch(source, instance_id, user_id) do
        :ok ->
          :ok

        {:error, reason} when attempt >= max_attempts ->
          notify_failure(source, reason)
          {:error, reason}

        {:error, reason} ->
          {:error, reason}
      end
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
    with :ok <- check_connection_health(source) do
      {:ok, run} = Sources.create_run(source.id, instance_id, user_id)

      case Fetcher.fetch(source) do
        {:ok, raw_entries} ->
          complete_fetch(source, run, raw_entries, instance_id, user_id)

        {:error, reason} ->
          Sources.complete_run(run, %{status: :failed, error: %{reason: inspect(reason)}})
          {:error, reason}
      end
    end
  end

  defp complete_fetch(source, run, raw_entries, instance_id, user_id) do
    keys = Enum.map(raw_entries, & &1["identity_key"])
    existing = Sources.existing_identity_keys(source.id, keys)

    new_raw = Enum.reject(raw_entries, fn e -> MapSet.member?(existing, e["identity_key"]) end)
    skipped = length(raw_entries) - length(new_raw)

    initial_status = if source.require_approval, do: "pending_review", else: "pending"
    new_raw = Enum.map(new_raw, &Map.put(&1, "status", initial_status))

    {inserted_count, new_entries} = Sources.insert_entries(source.id, new_raw, run.id)

    unless source.require_approval do
      Enum.each(new_entries, fn entry ->
        DeliveryWorker.enqueue(entry, source, instance_id, user_id)
      end)
    end

    Sources.touch_source(source, Sources.count_entries(source.id))

    Sources.complete_run(run, %{
      status: :succeeded,
      entries_fetched: length(raw_entries),
      entries_new: inserted_count,
      entries_skipped: skipped
    })

    Runtime.broadcast("content_feeder:#{instance_id}", {:run_completed, run.id})

    Task.start(fn ->
      Runtime.record_audit_event(user_id || "system", instance_id, %{
        action: "feeder.source.fetched",
        resource_type: "source",
        resource_id: source.id,
        metadata: %{entries_fetched: length(raw_entries), entries_new: inserted_count}
      })
    end)

    :ok
  end

  defp check_connection_health(%Source{source_connection_id: nil}), do: :ok

  defp check_connection_health(%Source{source_connection_id: conn_id} = source) do
    case Runtime.connection_health(conn_id) do
      {:unavailable, reason} ->
        Logger.warning("Source #{source.id} skipped: connection unavailable (#{reason})")
        {:error, {:connection_unavailable, reason}}

      _ ->
        :ok
    end
  end

  defp notify_failure(source, {:connection_unavailable, reason}) do
    Runtime.notify(
      source.notification_group_id,
      "Source unreachable",
      "\"#{source.name}\" could not be reached: #{reason}. All retry attempts exhausted.",
      %{source_id: source.id}
    )
  end

  defp notify_failure(source, reason) do
    Runtime.notify(
      source.notification_group_id,
      "Source fetch failed",
      "\"#{source.name}\" failed to fetch: #{inspect(reason)}. All retry attempts exhausted.",
      %{source_id: source.id}
    )
  end
end
