defmodule Contexla.Platform.ScheduledOperations do
  import Ecto.Query

  alias Contexla.Platform.Repo
  alias Contexla.Platform.ScheduledOperations.{CronMatcher, ScheduledOperation}

  def create(instance_id, attrs) do
    %ScheduledOperation{}
    |> ScheduledOperation.changeset(Map.put(attrs, :application_instance_id, instance_id))
    |> Repo.insert()
  end

  def list_for_instance(instance_id) do
    ScheduledOperation
    |> where([s], s.application_instance_id == ^instance_id)
    |> order_by([s], asc: s.inserted_at)
    |> Repo.all()
  end

  def update(id, instance_id, attrs) do
    case Repo.get_by(ScheduledOperation, id: id, application_instance_id: instance_id) do
      nil -> {:error, :not_found}
      sched -> sched |> ScheduledOperation.changeset(attrs) |> Repo.update()
    end
  end

  def delete(id, instance_id) do
    case Repo.get_by(ScheduledOperation, id: id, application_instance_id: instance_id) do
      nil -> {:error, :not_found}
      sched -> Repo.delete(sched)
    end
  end

  def due_now do
    now = DateTime.utc_now()

    ScheduledOperation
    |> where([s], s.enabled == true)
    |> Repo.all()
    |> Enum.filter(&CronMatcher.matches?(&1.cron_expression, now))
  end
end
