defmodule Contexla.Platform.Scheduling.Operations do
  @moduledoc "Context for managing and dispatching scheduled operations."

  import Ecto.Query

  alias Contexla.Platform.Accounts.{Scope, User}
  alias Contexla.Platform.Applications.InstanceMemberships
  alias Contexla.Platform.Repo
  alias Contexla.Platform.Scheduling.{Cron, Maintenance}
  alias Contexla.Platform.Scheduling.Operations.Operation

  def create(%Scope{user: %User{} = user}, instance_id, attrs) do
    with :ok <- InstanceMemberships.require_role(user, instance_id, [:owner, :editor]) do
      %Operation{}
      |> Operation.changeset(Map.put(attrs, :application_instance_id, instance_id))
      |> Repo.insert()
    end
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

  def update(%Scope{user: %User{} = user}, id, instance_id, attrs) do
    with :ok <- InstanceMemberships.require_role(user, instance_id, [:owner, :editor]),
         sched when not is_nil(sched) <-
           Repo.get_by(Operation, id: id, application_instance_id: instance_id) do
      sched |> Operation.changeset(attrs) |> Repo.update()
    else
      nil -> {:error, :not_found}
      err -> err
    end
  end

  def delete(%Scope{user: %User{} = user}, id, instance_id) do
    with :ok <- InstanceMemberships.require_role(user, instance_id, [:owner, :editor]),
         sched when not is_nil(sched) <-
           Repo.get_by(Operation, id: id, application_instance_id: instance_id) do
      Repo.delete(sched)
    else
      nil -> {:error, :not_found}
      err -> err
    end
  end

  def toggle(%Scope{user: %User{} = user}, id, instance_id, enabled) when is_boolean(enabled) do
    with :ok <- InstanceMemberships.require_role(user, instance_id, [:owner, :editor]),
         sched when not is_nil(sched) <-
           Repo.get_by(Operation, id: id, application_instance_id: instance_id) do
      sched |> Operation.changeset(%{enabled: enabled}) |> Repo.update()
    else
      nil -> {:error, :not_found}
      err -> err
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
