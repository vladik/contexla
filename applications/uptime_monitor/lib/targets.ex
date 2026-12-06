defmodule Contexla.Applications.UptimeMonitor.Targets do
  import Ecto.Query
  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.UptimeMonitor.{CheckResult, Target}

  def list(instance_id) do
    repo = Runtime.repo!()

    Target
    |> where([t], t.application_instance_id == ^instance_id)
    |> order_by([t], asc: t.inserted_at)
    |> repo.all()
  end

  def add(instance_id, attrs) do
    repo = Runtime.repo!()

    %Target{}
    |> Target.changeset(Map.put(attrs, "application_instance_id", instance_id))
    |> repo.insert()
  end

  def remove(target_id, instance_id) do
    repo = Runtime.repo!()

    case repo.get_by(Target, id: target_id, application_instance_id: instance_id) do
      nil -> {:error, :not_found}
      target -> repo.delete(target)
    end
  end

  @doc "Returns the most recent check result for each target in the instance."
  def latest_results(instance_id) do
    repo = Runtime.repo!()

    latest_times =
      CheckResult
      |> where([r], r.application_instance_id == ^instance_id)
      |> group_by([r], r.target_id)
      |> select([r], %{target_id: r.target_id, max_checked_at: max(r.checked_at)})

    CheckResult
    |> join(:inner, [r], l in subquery(latest_times),
      on: r.target_id == l.target_id and r.checked_at == l.max_checked_at
    )
    |> where([r], r.application_instance_id == ^instance_id)
    |> repo.all()
    |> Map.new(&{&1.target_id, &1})
  end

  def record_check(target_id, instance_id, status, response_time_ms, error \\ nil) do
    repo = Runtime.repo!()

    %CheckResult{}
    |> CheckResult.changeset(%{
      target_id: target_id,
      application_instance_id: instance_id,
      status: status,
      response_time_ms: response_time_ms,
      error: error,
      checked_at: DateTime.utc_now(:second)
    })
    |> repo.insert()
  end
end
