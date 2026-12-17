defmodule Contexla.Platform.Background.Workflows do
  @moduledoc """
  Tracks multi-step background workflow execution.

  A WorkflowRun records the lifecycle of a fan-out pattern: one coordinator
  job fans out N worker jobs, and the last worker to complete triggers the
  next stage. The key guarantees:

  - `fan_out/2` is idempotent: calling it twice on the same run (e.g. because
    the coordinator was retried) inserts jobs only once.
  - `step_completed/1` uses an atomic SQL increment so exactly one worker
    receives `:done` — the one whose increment brings `jobs_completed` up to
    `jobs_total`.
  - `step_failed/2` is idempotent; subsequent `step_completed` calls on a
    failed run are ignored.
  """

  import Ecto.Query

  alias Contexla.Platform.Background.{Queue, Workflows.WorkflowRun}
  alias Contexla.Platform.Repo

  @doc """
  Creates a new workflow run record.

  ## Options

  - `application_instance_id` — links the run to an application instance
  - `metadata` — arbitrary map stored with the run
  """
  @spec start_run(String.t(), keyword()) :: {:ok, WorkflowRun.t()} | {:error, Ecto.Changeset.t()}
  def start_run(type, opts \\ []) do
    attrs = %{
      type: type,
      application_instance_id: Keyword.get(opts, :application_instance_id),
      metadata: Keyword.get(opts, :metadata, %{}),
      started_at: DateTime.utc_now(:second)
    }

    %WorkflowRun{}
    |> WorkflowRun.create_changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Atomically sets `jobs_total` and inserts all worker jobs.

  If `jobs_total` is already set on the run (coordinator was retried),
  the update and insert are both skipped — a no-op. This prevents
  duplicate fan-out when the coordinator job is retried by Oban.

  Returns `{:ok, run}` in both cases.
  """
  @spec fan_out(binary(), [Oban.Job.t()]) :: {:ok, WorkflowRun.t()} | {:error, term()}
  def fan_out(run_id, jobs) when is_list(jobs) do
    total = length(jobs)

    result =
      Ecto.Multi.new()
      |> Ecto.Multi.update_all(
        :set_total,
        from(r in WorkflowRun, where: r.id == ^run_id and is_nil(r.jobs_total)),
        set: [jobs_total: total]
      )
      |> Ecto.Multi.run(:insert_jobs, fn _repo, %{set_total: {count, _}} ->
        if count == 1 do
          Queue.enqueue_all(jobs)
          {:ok, :inserted}
        else
          {:ok, :skipped}
        end
      end)
      |> Repo.transaction()

    case result do
      {:ok, _} -> {:ok, Repo.get!(WorkflowRun, run_id)}
      {:error, _, reason, _} -> {:error, reason}
    end
  end

  @doc """
  Atomically increments `jobs_completed`.

  Returns `{:ok, run, :done}` for the single caller whose increment
  brings `jobs_completed` up to `jobs_total`. All other callers receive
  `{:ok, run, :in_progress}`.

  Returns `{:ok, run, :in_progress}` if the run is already failed
  (the increment is applied but the status check short-circuits).
  """
  @spec step_completed(binary()) :: {:ok, WorkflowRun.t(), :done | :in_progress} | {:error, term()}
  def step_completed(run_id) do
    {1, [run]} =
      from(r in WorkflowRun, where: r.id == ^run_id)
      |> Repo.update_all([inc: [jobs_completed: 1]], returning: true)

    cond do
      run.status == :failed ->
        {:ok, run, :in_progress}

      run.jobs_total != nil and run.jobs_completed >= run.jobs_total ->
        {1, [completed_run]} =
          from(r in WorkflowRun, where: r.id == ^run_id and r.status == :running)
          |> Repo.update_all(
            [set: [status: :done, completed_at: DateTime.utc_now(:second)]],
            returning: true
          )

        {:ok, completed_run, :done}

      true ->
        {:ok, run, :in_progress}
    end
  end

  @doc "Marks a workflow run as failed. Idempotent."
  @spec step_failed(binary(), String.t()) :: {:ok, WorkflowRun.t()} | {:error, term()}
  def step_failed(run_id, reason) do
    {_count, runs} =
      from(r in WorkflowRun, where: r.id == ^run_id and r.status == :running)
      |> Repo.update_all(
        [set: [status: :failed, error: to_string(reason), completed_at: DateTime.utc_now(:second)]],
        returning: true
      )

    case runs do
      [run] -> {:ok, run}
      [] -> {:ok, Repo.get!(WorkflowRun, run_id)}
    end
  end

  @spec get_run(binary()) :: WorkflowRun.t() | nil
  def get_run(run_id), do: Repo.get(WorkflowRun, run_id)
end
