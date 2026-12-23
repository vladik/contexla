defmodule Contexla.Platform.Scheduling.Operations do
  @moduledoc "Context for managing and dispatching scheduled operations."

  import Ecto.Query, warn: false

  alias Contexla.Platform.Repo
  alias Contexla.Platform.Identity.{UserContext, User}
  alias Contexla.Platform.Scheduling.{Cron, Maintenance, Operation}

  def create(%UserContext{user: %User{}}, instance_id, attrs) do
    %Operation{}
    |> Operation.changeset(Map.put(attrs, :application_instance_id, instance_id))
    |> Repo.insert()
  end

  def list_for_instance(instance_id) do
    Operation
    |> where([s], s.application_instance_id == ^instance_id)
    |> order_by([s], asc: s.inserted_at)
    |> Repo.all()
  end

  def list_for_resource(instance_id, resource_id) do
    Operation
    |> where([s], s.application_instance_id == ^instance_id and s.resource_id == ^resource_id)
    |> order_by([s], asc: s.inserted_at)
    |> Repo.all()
  end

  def update(%UserContext{user: %User{}}, id, instance_id, attrs) do
    case Repo.get_by(Operation, id: id, application_instance_id: instance_id) do
      nil -> {:error, :not_found}
      sched -> sched |> Operation.changeset(attrs) |> Repo.update()
    end
  end

  def delete(%UserContext{user: %User{}}, id, instance_id) do
    case Repo.get_by(Operation, id: id, application_instance_id: instance_id) do
      nil -> {:error, :not_found}
      sched -> Repo.delete(sched)
    end
  end

  def toggle(%UserContext{user: %User{}}, id, instance_id, enabled) when is_boolean(enabled) do
    case Repo.get_by(Operation, id: id, application_instance_id: instance_id) do
      nil -> {:error, :not_found}
      sched -> sched |> Operation.changeset(%{enabled: enabled}) |> Repo.update()
    end
  end

  @doc """
  Returns all enabled operations whose cron expression fires at the current minute,
  excluding any whose resource is in an active maintenance window.
  """
  def due_now do
    now = DateTime.utc_now()

    Operation
    |> where([s], s.enabled == true)
    |> Repo.all()
    |> Enum.filter(&Cron.matches?(&1.cron_expression, now))
    |> Enum.reject(&in_resource_maintenance?/1)
  end

  defp in_resource_maintenance?(%{resource_id: nil}), do: false

  defp in_resource_maintenance?(%{application_instance_id: inst_id, resource_id: resource_id}) do
    Maintenance.in_maintenance?(inst_id, resource_id)
  end
end
