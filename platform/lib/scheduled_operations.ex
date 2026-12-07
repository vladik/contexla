defmodule Contexla.Platform.ScheduledOperations do
  import Ecto.Query

  alias Contexla.Platform.Accounts.{Scope, User}
  alias Contexla.Platform.Applications.InstanceMemberships
  alias Contexla.Platform.Repo
  alias Contexla.Platform.ScheduledOperations.{CronMatcher, ScheduledOperation}

  def create(%Scope{user: %User{} = user}, instance_id, attrs) do
    with :ok <- require_editor(user, instance_id) do
      %ScheduledOperation{}
      |> ScheduledOperation.changeset(Map.put(attrs, :application_instance_id, instance_id))
      |> Repo.insert()
    end
  end

  def list_for_instance(instance_id) do
    ScheduledOperation
    |> where([s], s.application_instance_id == ^instance_id)
    |> order_by([s], asc: s.inserted_at)
    |> Repo.all()
  end

  def update(%Scope{user: %User{} = user}, id, instance_id, attrs) do
    with :ok <- require_editor(user, instance_id),
         sched when not is_nil(sched) <-
           Repo.get_by(ScheduledOperation, id: id, application_instance_id: instance_id) do
      sched |> ScheduledOperation.changeset(attrs) |> Repo.update()
    else
      nil -> {:error, :not_found}
      err -> err
    end
  end

  def delete(%Scope{user: %User{} = user}, id, instance_id) do
    with :ok <- require_editor(user, instance_id),
         sched when not is_nil(sched) <-
           Repo.get_by(ScheduledOperation, id: id, application_instance_id: instance_id) do
      Repo.delete(sched)
    else
      nil -> {:error, :not_found}
      err -> err
    end
  end

  def toggle(%Scope{user: %User{} = user}, id, instance_id, enabled) when is_boolean(enabled) do
    with :ok <- require_editor(user, instance_id),
         sched when not is_nil(sched) <-
           Repo.get_by(ScheduledOperation, id: id, application_instance_id: instance_id) do
      sched |> ScheduledOperation.changeset(%{enabled: enabled}) |> Repo.update()
    else
      nil -> {:error, :not_found}
      err -> err
    end
  end

  def due_now do
    now = DateTime.utc_now()

    ScheduledOperation
    |> where([s], s.enabled == true)
    |> Repo.all()
    |> Enum.filter(&CronMatcher.matches?(&1.cron_expression, now))
  end

  defp require_editor(user, instance_id) do
    if InstanceMemberships.role_for(user, instance_id) in [:owner, :editor] do
      :ok
    else
      {:error, :forbidden}
    end
  end
end
