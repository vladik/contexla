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
      changeset = Recipient.changeset(%Recipient{}, attrs)

      with :ok <- allow_addition(changeset),
           {:ok, recipient} <- Repo.insert(changeset) do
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
      lock_group(recipient.group_id)

      with {:ok, deleted} <- Repo.delete(recipient) do
        bump_membership(deleted.group_id)
        {:ok, deleted}
      end
    end)
  end

  defp allow_addition(%Ecto.Changeset{valid?: false}), do: :ok

  defp allow_addition(changeset) do
    group = Ecto.Changeset.get_field(changeset, :group_id)

    if lock_group(group) &&
         Repo.aggregate(from(r in Recipient, where: r.group_id == ^group), :count) >= 1_000,
       do: {:error, :recipient_limit},
       else: :ok
  end

  defp lock_group(group_id) do
    Repo.one(from g in Group, where: g.id == ^group_id, lock: "FOR NO KEY UPDATE")
  end

  defp bump_membership(group_id) do
    Repo.update_all(from(g in Group, where: g.id == ^group_id), inc: [membership_revision: 1])
  end
end
