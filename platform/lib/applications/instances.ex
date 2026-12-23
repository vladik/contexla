defmodule Contexla.Platform.Applications.Instances do
  import Ecto.Query, warn: false

  alias Contexla.Platform.AuditLog
  alias Contexla.Platform.Applications.Instance
  alias Contexla.Platform.Repo

  def get!(id), do: Repo.get!(Instance, id)

  def get(id), do: Repo.get(Instance, id)

  def list_for_ids(ids) do
    Instance
    |> where([i], i.id in ^ids)
    |> order_by([i], asc: i.name)
    |> Repo.all()
  end

  def list_all_unscoped do
    Instance
    |> order_by([i], asc: i.name)
    |> Repo.all()
  end

  def transact_with_audit(changeset, ctx, operation, event_fn, after_fn \\ nil) do
    Repo.transaction(fn ->
      with {:ok, instance} <- apply(Repo, operation, [changeset]),
           {:ok, _event} <- AuditLog.record(ctx, event_fn.(instance)),
           :ok <- run_after(after_fn, instance) do
        instance
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  defp run_after(nil, _instance), do: :ok

  defp run_after(after_fn, instance) do
    case after_fn.(instance) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end
end
