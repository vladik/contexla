defmodule Contexla.Applications.ContentFeeder.Workers.DeliveryWorker do
  @moduledoc """
  Delivery phase: writes one Entry to its Source's destination connection.
  Analogous to CourierCMS RunItemWorker.

  Oban handles retries (max 5). Entry status stays :pending during retries and
  is only set to :failed when all attempts are exhausted. On success: :delivered.

  When no destination_connection_id is configured, the Source has no delivery
  target — the entry stays :pending. It will be delivered once a destination is
  configured and delivery is re-triggered.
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
  alias Contexla.Applications.ContentFeeder.{Source, Sources}

  @impl Oban.Worker
  def perform(%Oban.Job{
        attempt: attempt,
        max_attempts: max_attempts,
        args:
          %{
            "entry_id" => entry_id,
            "source_id" => source_id,
            "instance_id" => instance_id
          } = args
      }) do
    user_id = Map.get(args, "user_id")
    entry = Sources.get_entry!(entry_id)

    if entry.status in [:delivered, :skipped] do
      :ok
    else
      source = Sources.get_source!(source_id)

      case deliver(entry, source, instance_id, user_id) do
        :ok ->
          Runtime.broadcast("content_feeder:#{instance_id}", {:entry_updated, entry_id})
          :ok

        {:error, reason} when attempt >= max_attempts ->
          Sources.mark_entry_failed(entry)
          Runtime.broadcast("content_feeder:#{instance_id}", {:entry_updated, entry_id})

          Runtime.notify(
            source.notification_group_id,
            "Entry delivery failed",
            "Entry \"#{entry.title || entry.identity_key}\" from \"#{source.name}\" could not be delivered after #{max_attempts} attempts.",
            %{source_id: source.id, entry_id: entry.id}
          )

          {:error, reason}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  def enqueue(entry, %Source{} = source, instance_id, user_id \\ nil) do
    Runtime.enqueue(__MODULE__, %{
      "entry_id" => entry.id,
      "source_id" => source.id,
      "instance_id" => instance_id,
      "user_id" => user_id
    })
  end

  defp deliver(_entry, %Source{destination_connection_id: nil}, _instance_id, _user_id) do
    # No destination configured — leave entry at :pending.
    # Caller should not enqueue delivery until destination_connection_id is set.
    :ok
  end

  defp deliver(entry, %Source{destination_connection_id: conn_id} = source, instance_id, user_id) do
    path = source.destination_path || "/entries"

    case Runtime.gateway_write(conn_id, path, %{method: :post, payload: entry_payload(entry, source)}) do
      {:ok, _} ->
        Sources.mark_entry_delivered(entry)

        Task.start(fn ->
          Runtime.record_audit_event(user_id || "system", instance_id, %{
            action: "feeder.entry.delivered",
            resource_type: "entry",
            resource_id: entry.id,
            metadata: %{source_id: source.id}
          })
        end)

        :ok

      {:error, reason} ->
        Logger.warning("DeliveryWorker failed for entry #{entry.id}: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp entry_payload(entry, source) do
    %{
      "identity_key" => entry.identity_key,
      "title" => entry.title,
      "url" => entry.url,
      "author" => entry.author,
      "summary" => entry.summary,
      "published_at" => entry.published_at && DateTime.to_iso8601(entry.published_at),
      "raw" => entry.raw,
      "source_id" => source.id,
      "source_name" => source.name
    }
  end
end
