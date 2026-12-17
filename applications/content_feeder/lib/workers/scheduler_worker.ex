defmodule Contexla.Applications.ContentFeeder.Workers.SchedulerWorker do
  @moduledoc """
  Periodic worker that enqueues FetchWorker for every active feed whose
  cron expression matches the current time.

  Runs every minute via the platform schedule. Each instance's feeds are
  evaluated independently so a slow feed does not block others.
  """

  use Contexla.Applications.Sdk.Worker,
    queue: :content_feeder_default,
    max_attempts: 1

  import Ecto.Query
  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.ContentFeeder.{Feed, Workers.FetchWorker}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"instance_id" => instance_id}}) do
    now = DateTime.utc_now()

    Feed
    |> where(application_instance_id: ^instance_id, status: :active)
    |> where([f], not is_nil(f.cron_expression))
    |> Runtime.repo!().all()
    |> Enum.each(fn feed ->
      if cron_matches?(feed.cron_expression, now) do
        FetchWorker.enqueue(feed, instance_id)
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
