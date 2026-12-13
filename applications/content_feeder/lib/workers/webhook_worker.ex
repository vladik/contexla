defmodule Contexla.Applications.ContentFeeder.Workers.WebhookWorker do
  @moduledoc """
  Processes an inbound webhook payload for a webhook-type Source.

  Triggered by the platform when an HTTP connector receives a request on a
  connection associated with a webhook Source. Normalizes the payload,
  deduplicates, inserts new entries linked to the Run, and fans out to
  DeliveryWorker — the same pipeline as FetchWorker but push-driven.

  Notifications fire only on the final attempt.
  """

  use Oban.Worker,
    queue: :content_feeder_default,
    max_attempts: 3

  require Logger

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.ContentFeeder.{Source, Sources, Fetcher}
  alias Contexla.Applications.ContentFeeder.Workers.DeliveryWorker

  @impl Oban.Worker
  def perform(%Oban.Job{
        attempt: attempt,
        max_attempts: max_attempts,
        args:
          %{
            "source_id" => source_id,
            "instance_id" => instance_id,
            "payload" => payload
          } = args
      }) do
    user_id = Map.get(args, "user_id")
    source = Sources.get_source!(source_id)

    if source.status == :paused do
      Logger.info("Skipping paused webhook source #{source_id}")
      :ok
    else
      case process(source, instance_id, user_id, payload) do
        :ok ->
          :ok

        {:error, reason} when attempt >= max_attempts ->
          Runtime.notify(
            source.notification_group_id,
            "Webhook processing failed",
            "\"#{source.name}\" could not process incoming webhook: #{inspect(reason)}. All retry attempts exhausted.",
            %{source_id: source.id}
          )

          {:error, reason}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  def enqueue(%Source{} = source, payload, instance_id, user_id \\ nil) do
    Runtime.enqueue(__MODULE__, %{
      "source_id" => source.id,
      "instance_id" => instance_id,
      "user_id" => user_id,
      "payload" => payload
    })
  end

  defp process(source, instance_id, user_id, payload) do
    {:ok, run} = Sources.create_run(source.id, instance_id, user_id)

    case Fetcher.parse_body(:json, payload) do
      {:ok, raw_entries} ->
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
        :ok

      {:error, reason} ->
        Sources.complete_run(run, %{status: :failed, error: %{reason: inspect(reason)}})
        {:error, reason}
    end
  end
end
