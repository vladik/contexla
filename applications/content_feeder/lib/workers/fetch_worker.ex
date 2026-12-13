defmodule Contexla.Applications.ContentFeeder.Workers.FetchWorker do
  @moduledoc """
  Fetches a Source, deduplicates items, stores new ones, and updates run history.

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
  alias Contexla.Applications.ContentFeeder.{Source, Sources, Item}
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
      {:ok, raw_items} ->
        keys = Enum.map(raw_items, & &1["identity_key"])
        existing = Sources.existing_identity_keys(source.id, keys)

        new_items = Enum.reject(raw_items, fn item -> MapSet.member?(existing, item["identity_key"]) end)
        skipped = length(raw_items) - length(new_items)

        {inserted_count, _} = Sources.insert_items(source.id, new_items)

        total_count = count_items(source.id)
        Sources.touch_source(source, total_count)

        Sources.complete_run(run, %{
          status: :succeeded,
          items_fetched: length(raw_items),
          items_new: inserted_count,
          items_skipped: skipped
        })

        Runtime.record_audit_event(user_id || "system", instance_id, %{
          action: "feeder.source.fetched",
          resource_type: "source",
          resource_id: source.id,
          metadata: %{items_fetched: length(raw_items), items_new: inserted_count}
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

  defp count_items(source_id) do
    import Ecto.Query

    Item
    |> where(source_id: ^source_id)
    |> select([i], count(i.id))
    |> Runtime.repo!().one()
  end
end
