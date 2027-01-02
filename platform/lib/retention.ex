defmodule Contexla.Platform.Retention do
  use Contexla.Platform.Execution.Worker, queue: :default, max_attempts: 1

  import Ecto.Query

  alias Contexla.Platform.Repo
  alias Contexla.Platform.System
  alias Contexla.Platform.Connections.Event
  alias Contexla.Platform.Operations.Run
  alias Contexla.Platform.Webhooks.Deliveries, as: WebhookDeliveries
  alias Contexla.Platform.Notifications.History

  @impl true
  def perform(%Job{}) do
    runs_days = parse_days(System.get_setting("retention_runs_days"), 90)
    deliveries_days = parse_days(System.get_setting("retention_deliveries_days"), 30)
    events_days = parse_days(System.get_setting("retention_events_days"), 30)

    prune(Run, :started_at, runs_days)
    WebhookDeliveries.prune(deliveries_days, DateTime.utc_now())
    prune(Event, :inserted_at, events_days)

    {:ok, :pruned} = History.prune(deliveries_days, DateTime.utc_now())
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
