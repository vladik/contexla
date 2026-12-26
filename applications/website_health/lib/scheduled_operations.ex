defmodule Contexla.Applications.WebsiteHealth.ScheduledOperations do
  import Ecto.Query

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.WebsiteHealth.ScheduledOperation

  def list_for_monitor(monitor_id) do
    from(s in ScheduledOperation,
      where: s.monitor_id == ^monitor_id,
      order_by: [asc: s.operation_type]
    )
    |> Runtime.repo!().all()
  end

  def get_by_operation(monitor_id, operation_type) do
    Runtime.repo!().get_by(ScheduledOperation,
      monitor_id: monitor_id,
      operation_type: operation_type
    )
  end

  def upsert(monitor_id, instance_id, operation_type, attrs \\ %{}) do
    repo = Runtime.repo!()
    base = %{monitor_id: monitor_id, instance_id: instance_id, operation_type: operation_type}

    case repo.get_by(ScheduledOperation, monitor_id: monitor_id, operation_type: operation_type) do
      nil ->
        %ScheduledOperation{}
        |> ScheduledOperation.changeset(Map.merge(base, attrs))
        |> repo.insert()

      existing ->
        existing
        |> ScheduledOperation.changeset(attrs)
        |> repo.update()
    end
  end

  def upsert_for_monitor(monitor_id, instance_id, operation_types, cron_expression) do
    Enum.map(operation_types, fn op_type ->
      upsert(monitor_id, instance_id, op_type, %{
        cron_expression: cron_expression,
        enabled: true
      })
    end)
  end

  def mark_triggered(id) do
    from(s in ScheduledOperation, where: s.id == ^id)
    |> Runtime.repo!().update_all(set: [last_triggered_at: DateTime.utc_now(:second)])
  end

  def pause(monitor_id) do
    from(s in ScheduledOperation, where: s.monitor_id == ^monitor_id)
    |> Runtime.repo!().update_all(set: [paused: true])
  end

  def resume(monitor_id) do
    from(s in ScheduledOperation, where: s.monitor_id == ^monitor_id)
    |> Runtime.repo!().update_all(set: [paused: false])
  end

  def delete_for_monitor(monitor_id) do
    from(s in ScheduledOperation, where: s.monitor_id == ^monitor_id)
    |> Runtime.repo!().delete_all()
  end

  def delete_by_operation(monitor_id, operation_type) do
    from(s in ScheduledOperation,
      where: s.monitor_id == ^monitor_id and s.operation_type == ^operation_type
    )
    |> Runtime.repo!().delete_all()
  end
end
