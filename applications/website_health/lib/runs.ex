defmodule Contexla.Applications.WebsiteHealth.Runs do
  import Ecto.Query

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.WebsiteHealth.Run

  def create(instance_id, actor_id, jobs_total, initial_steps \\ %{}, opts \\ []) do
    %Run{}
    |> Run.changeset(%{
      instance_id: instance_id,
      monitor_id: Keyword.get(opts, :monitor_id),
      actor_id: actor_id,
      status: :running,
      jobs_total: jobs_total,
      jobs_completed: 0,
      steps: initial_steps,
      started_at: DateTime.utc_now(:second)
    })
    |> Runtime.repo!().insert()
  end

  def get(run_id) do
    Runtime.repo!().get(Run, run_id)
  end

  def get!(run_id) do
    Runtime.repo!().get!(Run, run_id)
  end

  def step_status(run_id, step_key) do
    case Runtime.repo!().get(Run, run_id) do
      nil -> nil
      run -> get_in(run.steps, [step_key])
    end
  end

  def update_step(run_id, step_key, step_status) when step_status in [:running, :done, :failed] do
    patch = %{step_key => to_string(step_status)}

    from(r in Run,
      where: r.id == ^run_id,
      update: [set: [steps: fragment("steps || ?::jsonb", ^patch)]]
    )
    |> Runtime.repo!().update_all([])

    :ok
  end

  def list_recent(instance_id, limit \\ 10) do
    from(r in Run,
      where: r.instance_id == ^instance_id,
      order_by: [desc: r.inserted_at],
      limit: ^limit
    )
    |> Runtime.repo!().all()
  end

  def list_recent_for_monitor(monitor_id, limit \\ 10) do
    from(r in Run,
      where: r.monitor_id == ^monitor_id,
      order_by: [desc: r.inserted_at],
      limit: ^limit
    )
    |> Runtime.repo!().all()
  end

  def latest(instance_id) do
    from(r in Run,
      where: r.instance_id == ^instance_id,
      order_by: [desc: r.inserted_at],
      limit: 1
    )
    |> Runtime.repo!().one()
  end

  def latest_for_monitor(monitor_id) do
    from(r in Run,
      where: r.monitor_id == ^monitor_id,
      order_by: [desc: r.inserted_at],
      limit: 1
    )
    |> Runtime.repo!().one()
  end

  def mark_succeeded(run_id, summary \\ %{}) do
    case Runtime.repo!().get(Run, run_id) do
      nil ->
        {:error, :not_found}

      run ->
        run
        |> Run.status_changeset(%{
          status: :succeeded,
          summary: summary,
          completed_at: DateTime.utc_now(:second)
        })
        |> Runtime.repo!().update()
    end
  end

  def mark_failed(run_id, error) do
    case Runtime.repo!().get(Run, run_id) do
      nil ->
        {:error, :not_found}

      run ->
        run
        |> Run.status_changeset(%{
          status: :failed,
          summary: %{"error" => inspect(error)},
          completed_at: DateTime.utc_now(:second)
        })
        |> Runtime.repo!().update()
    end
  end
end
