defmodule Contexla.Applications.WebsiteHealth.Monitors do
  import Ecto.Query

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.WebsiteHealth.{Monitor, CheckResult, Page}

  def list(instance_id) do
    from(m in Monitor,
      where: m.instance_id == ^instance_id,
      order_by: [asc: m.inserted_at]
    )
    |> Runtime.repo!().all()
  end

  def get(monitor_id, instance_id) do
    case Runtime.repo!().get_by(Monitor, id: monitor_id, instance_id: instance_id) do
      nil -> {:error, :not_found}
      monitor -> {:ok, monitor}
    end
  end

  def get!(monitor_id) do
    Runtime.repo!().get!(Monitor, monitor_id)
  end

  def create(instance_id, attrs) do
    %Monitor{}
    |> Monitor.changeset(Map.put(attrs, "instance_id", instance_id))
    |> Runtime.repo!().insert()
  end

  def update(monitor, attrs) do
    monitor
    |> Monitor.changeset(attrs)
    |> Runtime.repo!().update()
  end

  def delete(monitor_id, instance_id) do
    case Runtime.repo!().get_by(Monitor, id: monitor_id, instance_id: instance_id) do
      nil -> {:error, :not_found}
      monitor -> Runtime.repo!().delete(monitor)
    end
  end

  def page_counts(instance_id) do
    monitor_ids =
      from(m in Monitor, where: m.instance_id == ^instance_id, select: m.id)
      |> Runtime.repo!().all()

    from(p in Page,
      where: p.monitor_id in ^monitor_ids,
      group_by: p.monitor_id,
      select: {p.monitor_id, count(p.id)}
    )
    |> Runtime.repo!().all()
    |> Map.new()
  end

  def page_health_counts(instance_id) do
    monitor_ids =
      from(m in Monitor, where: m.instance_id == ^instance_id, select: m.id)
      |> Runtime.repo!().all()

    from(p in Page,
      where: p.monitor_id in ^monitor_ids,
      group_by: [p.monitor_id, p.health_state],
      select: {p.monitor_id, p.health_state, count(p.id)}
    )
    |> Runtime.repo!().all()
    |> Enum.reduce(%{}, fn {monitor_id, state, count}, acc ->
      key = state || :unknown

      Map.update(acc, monitor_id, %{key => count}, fn m ->
        Map.update(m, key, count, &(&1 + count))
      end)
    end)
  end

  def update_health_state(monitor_id, new_state) do
    now = DateTime.utc_now(:second)

    sets =
      [health_state: new_state] ++
        case new_state do
          :healthy -> [last_healthy_at: now]
          s when s in [:degraded, :failed] -> [last_failed_at: now]
          _ -> []
        end

    from(m in Monitor, where: m.id == ^monitor_id)
    |> Runtime.repo!().update_all(set: sets)

    :ok
  end

  def latest_status_per_monitor(instance_id) do
    monitor_ids =
      from(m in Monitor, where: m.instance_id == ^instance_id, select: m.id)
      |> Runtime.repo!().all()

    page_ids =
      from(p in Page, where: p.monitor_id in ^monitor_ids, select: {p.id, p.monitor_id})
      |> Runtime.repo!().all()

    page_to_monitor = Map.new(page_ids)
    all_page_ids = Map.keys(page_to_monitor)

    latest =
      from(cr in CheckResult,
        where: cr.page_id in ^all_page_ids,
        order_by: [desc: cr.checked_at],
        distinct: cr.page_id,
        select: {cr.page_id, cr.health_verdict}
      )
      |> Runtime.repo!().all()

    Enum.reduce(latest, %{}, fn {page_id, verdict}, acc ->
      monitor_id = Map.get(page_to_monitor, page_id)

      current =
        Map.get(acc, monitor_id, %{healthy: 0, failing: 0, unknown: 0})

      updated =
        case verdict do
          :healthy -> Map.update!(current, :healthy, &(&1 + 1))
          v when v in [:failed, :degraded] -> Map.update!(current, :failing, &(&1 + 1))
          _ -> Map.update!(current, :unknown, &(&1 + 1))
        end

      Map.put(acc, monitor_id, updated)
    end)
  end
end
