defmodule Contexla.Platform.Tools.QueueTimeoutSweeper do
  @moduledoc """
  Periodic worker that expires pending tool invocations past their configured
  `queue_timeout_seconds`. Runs every minute on every node.

  The underlying SQL update is conditional on `status = 'pending'`, so concurrent
  runs on multiple nodes are safe — each row is updated at most once.

  When an invocation expires here, DispatchWorker will eventually pick up the
  still-pending Oban job and discard it via `{:discard, :invocation_not_pending}`.
  """

  use Contexla.Platform.Execution.Worker, queue: :default, max_attempts: 1

  require Logger

  alias Contexla.Platform.Tools

  @impl true
  def perform(%Job{}) do
    expired = Tools.expire_timed_out()

    if expired > 0 do
      Logger.info("QueueTimeoutSweeper: expired #{expired} pending invocations")
    end

    abandoned = Tools.expire_abandoned()

    if abandoned > 0 do
      Logger.info("QueueTimeoutSweeper: recovered #{abandoned} abandoned running invocations")
    end

    :ok
  end
end
