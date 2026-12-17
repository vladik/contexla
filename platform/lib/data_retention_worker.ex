defmodule Contexla.Platform.DataRetentionWorker do
  use Contexla.Platform.Background.Worker, queue: :default, max_attempts: 1

  import Ecto.Query

  alias Contexla.Platform.{PlatformSettings, Repo}
  alias Contexla.Platform.Connections.Events.Event
  alias Contexla.Platform.OperationRuns.Run
  alias Contexla.Platform.OutboundWebhooks.Delivery

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    runs_days = parse_days(PlatformSettings.get("retention_runs_days"), 90)
    deliveries_days = parse_days(PlatformSettings.get("retention_deliveries_days"), 30)
    events_days = parse_days(PlatformSettings.get("retention_events_days"), 30)

    prune(Run, :started_at, runs_days)
    prune(Delivery, :inserted_at, deliveries_days)
    prune(Event, :inserted_at, events_days)

    :ok
  end

  defp prune(schema, field, days) do
    cutoff = DateTime.add(DateTime.utc_now(), -days * 86_400, :second)
    Repo.delete_all(from r in schema, where: field(r, ^field) < ^cutoff, limit: 1000)
  end

  defp parse_days(nil, default), do: default

  defp parse_days(str, default) do
    case Integer.parse(str) do
      {n, ""} when n > 0 -> n
      _ -> default
    end
  end
end
