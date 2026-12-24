defmodule Contexla.Applications.Sdk.Workflow do
  @moduledoc """
  Workflow coordination API for Contexla applications.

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

  alias Contexla.Applications.Sdk.Runtime

  @doc "Starts a new tracked workflow run."
  def start(type, opts \\ []), do: Runtime.workflow_start(type, opts)

  @doc """
  Fans out a list of Oban job changesets atomically. Idempotent on retry.

  Pass the `workflow_run_id` in every job's args so the telemetry handler
  can call `step_failed` automatically on permanent job failure.
  """
  def fan_out(run_id, jobs, _opts \\ []), do: Runtime.workflow_fan_out(run_id, jobs)

  @doc "Enqueues a job without workflow tracking (fire-and-forget)."
  def dispatch(worker_mod, args, opts \\ []), do: Runtime.enqueue(worker_mod, args, opts)

  @doc """
  Marks one step as completed. Returns `{:ok, run, :done}` for the caller
  that completes the last step; all others get `{:ok, run, :in_progress}`.
  """
  def step_done(run_id), do: Runtime.workflow_step_done(run_id)

  @doc "Marks the workflow run as failed. Idempotent."
  def step_failed(run_id, reason), do: Runtime.workflow_step_failed(run_id, reason)
end
