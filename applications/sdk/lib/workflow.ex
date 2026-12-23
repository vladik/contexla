defmodule Contexla.Applications.Sdk.Workflow do
  @moduledoc """
  Workflow coordination API for Contexla applications.

  Wraps `Background.Workflows` and `Background.Queue` so app workers can
  coordinate fan-out execution without importing platform internals directly.

  ## Usage in a coordinator worker

      def perform(%Job{args: %{"run_id" => run_id, "instance_id" => instance_id}}) do
        {:ok, wf} = Workflow.start("my_app.check", application_instance_id: instance_id)

        jobs = build_step_jobs(run_id, wf.id)
        {:ok, _} = Workflow.fan_out(wf.id, jobs)

        :ok
      end

  ## Usage in a step worker

      def perform(%Job{args: %{"workflow_run_id" => wf_id} = args}) do
        with {:ok, _result} <- do_work(args) do
          case Workflow.step_done(wf_id) do
            {:ok, _, :done} -> enqueue_aggregator(args)
            {:ok, _, :in_progress} -> :ok
          end
        else
          {:error, reason} ->
            Workflow.step_failed(wf_id, reason)
            {:error, reason}
        end
      end
  """

  alias Contexla.Platform.Background.{Queue, Workflows}

  @compile {:no_warn_undefined, [Contexla.Platform.Background.Workflows, Contexla.Platform.Background.Queue]}

  @doc "Starts a new tracked workflow run."
  def start(type, opts \\ []), do: Workflows.start_run(type, opts)

  @doc """
  Fans out a list of Oban job changesets atomically. Idempotent on retry.

  Pass the `workflow_run_id` in every job's args so the telemetry handler
  can call `step_failed` automatically on permanent job failure.
  """
  def fan_out(run_id, jobs, _opts \\ []), do: Workflows.fan_out(run_id, jobs)

  @doc "Enqueues a job without workflow tracking (fire-and-forget)."
  def dispatch(worker_mod, args, opts \\ []), do: Queue.enqueue(worker_mod.new(args, opts))

  @doc """
  Marks one step as completed. Returns `{:ok, run, :done}` for the caller
  that completes the last step; all others get `{:ok, run, :in_progress}`.
  """
  def step_done(run_id), do: Workflows.step_completed(run_id)

  @doc "Marks the workflow run as failed. Idempotent."
  def step_failed(run_id, reason), do: Workflows.step_failed(run_id, reason)
end
