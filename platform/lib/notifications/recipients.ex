defmodule Contexla.Platform.Notifications.Recipients do
  import Ecto.Query, warn: false

  alias Contexla.Platform.Notifications.{Group, Recipient}
  alias Contexla.Platform.Repo

  def list_for_group(group_id) do
    Recipient
    |> where([r], r.group_id == ^group_id)
    |> order_by([r], asc: r.inserted_at)
    |> Repo.all()
  end

  def insert(attrs) do
    Repo.transact(fn ->
      with {:ok, recipient} <- %Recipient{} |> Recipient.changeset(attrs) |> Repo.insert() do
        bump_membership(recipient.group_id)
        {:ok, recipient}
      end
    end)
  end

  def get_by_id(id), do: Repo.get(Recipient, id)

  def get_by_id_and_group(id, group_id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         {:ok, group_uuid} <- Ecto.UUID.cast(group_id) do
      Repo.get_by(Recipient, id: uuid, group_id: group_uuid)
    else
      :error -> nil
    end
  end

  def delete(%Recipient{} = recipient) do
    Repo.transact(fn ->
      with {:ok, deleted} <- Repo.delete(recipient) do
        bump_membership(deleted.group_id)
        {:ok, deleted}
      end
    end)
  end

  defp bump_membership(group_id) do
    Repo.update_all(from(g in Group, where: g.id == ^group_id), inc: [membership_revision: 1])
  end
end
