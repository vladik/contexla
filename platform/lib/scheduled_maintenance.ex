defmodule Contexla.Platform.ScheduledMaintenance do
  @moduledoc """
  Platform-level maintenance windows for scheduled operations.

  A maintenance window is a recurring time period during which scheduled
  operations for a specific resource are suppressed. Apps create windows
  per resource (e.g. per Feed, per Monitor) via the SDK. The platform
  checks active windows in `ScheduledOperations.due_now/0` automatically.
  """

  import Ecto.Query

  alias Contexla.Platform.Accounts.{Scope, User}
  alias Contexla.Platform.Applications.InstanceMemberships
  alias Contexla.Platform.Repo
  alias Contexla.Platform.ScheduledMaintenance.Window
  alias Contexla.Platform.ScheduledOperations.CronMatcher

  def create(%Scope{user: %User{} = user}, instance_id, attrs) do
    with :ok <- InstanceMemberships.require_role(user, instance_id, [:owner, :editor]) do
      %Window{}
      |> Window.changeset(Map.merge(attrs, %{application_instance_id: instance_id}))
      |> Repo.insert()
    end
  end

  def list_for_resource(instance_id, resource_id) do
    Window
    |> where([w], w.application_instance_id == ^instance_id and w.resource_id == ^resource_id)
    |> order_by([w], asc: w.inserted_at)
    |> Repo.all()
  end

  def list_for_instance(instance_id) do
    Window
    |> where([w], w.application_instance_id == ^instance_id)
    |> order_by([w], asc: w.inserted_at)
    |> Repo.all()
  end

  def delete(%Scope{user: %User{} = user}, id, instance_id) do
    with :ok <- InstanceMemberships.require_role(user, instance_id, [:owner, :editor]),
         window when not is_nil(window) <-
           Repo.get_by(Window, id: id, application_instance_id: instance_id) do
      Repo.delete(window)
    else
      nil -> {:error, :not_found}
      err -> err
    end
  end

  @doc """
  Returns true if the given resource is currently within an active maintenance window.

  Called by `ScheduledOperations.due_now/0` to suppress operations during
  declared maintenance periods. Apps can also call this via `Runtime.in_maintenance?/2`
  before triggering manual runs.
  """
  @spec in_maintenance?(binary(), String.t()) :: boolean()
  def in_maintenance?(instance_id, resource_id, now \\ DateTime.utc_now()) do
    Window
    |> where([w], w.application_instance_id == ^instance_id and w.resource_id == ^resource_id and w.enabled == true)
    |> Repo.all()
    |> Enum.any?(&active_window?(&1, now))
  end

  # A window is active if the cron expression fired at any minute within [now - duration, now].
  # Cron has 1-minute resolution; we walk backwards from now one minute at a time.
  defp active_window?(%Window{cron_expression: cron, duration_seconds: duration}, now) do
    steps = div(duration, 60) + 1
    start = DateTime.add(now, -duration, :second)

    Enum.any?(0..steps, fn n ->
      t = DateTime.add(start, n * 60, :second)
      DateTime.compare(t, now) != :gt and CronMatcher.matches?(cron, t)
    end)
  end
end
