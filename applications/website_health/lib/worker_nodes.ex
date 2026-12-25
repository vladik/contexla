defmodule Contexla.Applications.WebsiteHealth.WorkerNodes do
  import Ecto.Query

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.WebsiteHealth.WorkerNode

  def list do
    from(w in WorkerNode, order_by: [asc: w.name])
    |> Runtime.repo!().all()
  end

  def list_available do
    from(w in WorkerNode, where: w.status == "available", order_by: [asc: w.name])
    |> Runtime.repo!().all()
  end

  def list_for_location(location_id) do
    from(w in WorkerNode, where: w.location_id == ^location_id, order_by: [asc: w.name])
    |> Runtime.repo!().all()
  end

  def get(id) do
    case Runtime.repo!().get(WorkerNode, id) do
      nil -> {:error, :not_found}
      worker -> {:ok, worker}
    end
  end

  def create(attrs) do
    %WorkerNode{}
    |> WorkerNode.changeset(attrs)
    |> Runtime.repo!().insert()
  end

  def update(worker, attrs) do
    worker
    |> WorkerNode.changeset(attrs)
    |> Runtime.repo!().update()
  end

  def mark_seen(id) do
    now = DateTime.utc_now(:second)

    from(w in WorkerNode, where: w.id == ^id)
    |> Runtime.repo!().update_all(set: [last_seen_at: now, status: "available"])

    :ok
  end

  def mark_offline(id) do
    from(w in WorkerNode, where: w.id == ^id)
    |> Runtime.repo!().update_all(set: [status: "offline"])

    :ok
  end
end
