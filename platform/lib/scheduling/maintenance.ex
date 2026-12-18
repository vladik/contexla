defmodule Contexla.Platform.Scheduling.Maintenance do
  @moduledoc """
  Platform-level maintenance windows for scheduled operations.

  A maintenance window is a recurring time period during which scheduled
  operations for a specific resource are suppressed. Apps create windows
  per resource (e.g. per Feed, per Monitor) via the SDK. The platform
  checks active windows in `Operations.due_now/0` automatically.
  """

  import Ecto.Query

  alias Contexla.Platform.Accounts.{Scope, User}
  alias Contexla.Platform.Applications.InstanceMemberships
  alias Contexla.Platform.Repo
  alias Contexla.Platform.Scheduling.{Cron, MaintenanceMaintenanceWindow}

  def create(%Scope{user: %User{} = user}, instance_id, attrs) do
    with :ok <- InstanceMemberships.require_role(user, instance_id, [:owner, :editor]) do
      %MaintenanceWindow{}
      |> MaintenanceWindow.changeset(Map.merge(attrs, %{application_instance_id: instance_id}))
      |> Repo.insert()
    end
  end

  def list_for_resource(instance_id, resource_id) do
    MaintenanceWindow
    |> where([w], w.application_instance_id == ^instance_id and w.resource_id == ^resource_id)
    |> order_by([w], asc: w.inserted_at)
    |> Repo.all()
  end

  def list_for_instance(instance_id) do
    MaintenanceWindow
    |> where([w], w.application_instance_id == ^instance_id)
    |> order_by([w], asc: w.inserted_at)
    |> Repo.all()
  end

  def delete(%Scope{user: %User{} = user}, id, instance_id) do
    with :ok <- InstanceMemberships.require_role(user, instance_id, [:owner, :editor]),
         window when not is_nil(window) <-
           Repo.get_by(MaintenanceWindow, id: id, application_instance_id: instance_id) do
      Repo.delete(window)
    else
      nil -> {:error, :not_found}
      err -> err
    end
  end

  @doc """
  Returns true if the given resource is currently within an active maintenance window.

  Called by `Operations.due_now/0` to suppress operations during declared maintenance
  periods. Apps can also call this via `Runtime.in_maintenance?/2` before manual runs.
  """
  @spec in_maintenance?(binary(), String.t()) :: boolean()
  def in_maintenance?(instance_id, resource_id, now \\ DateTime.utc_now()) do
    MaintenanceWindow
    |> where(
      [w],
      w.application_instance_id == ^instance_id and w.resource_id == ^resource_id and
        w.enabled == true
    )
    |> Repo.all()
    |> Enum.any?(&active_window?(&1, now))
  end

  # A window is active if the cron expression last fired within `duration_seconds` of now.
  defp active_window?(%MaintenanceWindow{cron_expression: cron, duration_seconds: duration}, now) do
    case Cron.previous_run(cron, now) do
      nil -> false
      last_fired -> DateTime.diff(now, last_fired, :second) < duration
    end
  end
end
