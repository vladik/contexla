defmodule Contexla.Applications.ContentFeeder.Workers.SchedulerWorker do
  @moduledoc """
  Periodic worker that enqueues FetchWorker for every active source whose
  cron expression matches the current time.

  Runs every minute via the platform schedule. Each instance's sources are
  evaluated independently so a slow source does not block others.
  """

  use Oban.Worker,
    queue: :content_feeder_default,
    max_attempts: 1

  import Ecto.Query
  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.ContentFeeder.{Source, Workers.FetchWorker}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"instance_id" => instance_id}}) do
    now = DateTime.utc_now()

    Source
    |> where(application_instance_id: ^instance_id, status: :active)
    |> where([s], not is_nil(s.cron_expression))
    |> Runtime.repo!().all()
    |> Enum.each(fn source ->
      if cron_matches?(source.cron_expression, now) do
        FetchWorker.enqueue(source, instance_id)
      end
    end)

    :ok
  end

  defp cron_matches?(expression, now) do
    case Crontab.CronExpression.Parser.parse(expression) do
      {:ok, parsed} -> Crontab.DateChecker.matches_date?(parsed, now)
      _ -> false
    end
  end
end
