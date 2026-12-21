defmodule Contexla.Platform.Notifications.Recipients do
  import Ecto.Query, warn: false

  alias Contexla.Platform.Notifications.Recipient
  alias Contexla.Platform.Repo

  def list_for_group(group_id) do
    Recipient
    |> where([r], r.group_id == ^group_id)
    |> order_by([r], asc: r.inserted_at)
    |> Repo.all()
  end

  def list_verified_for_group(group_id) do
    Recipient
    |> where([r], r.group_id == ^group_id and not is_nil(r.verified_at))
    |> Repo.all()
  end

  def insert(attrs) do
    %Recipient{}
    |> Recipient.changeset(attrs)
    |> Repo.insert()
  end

  def get_by_id(id), do: Repo.get(Recipient, id)

  def get_by_id_and_group(id, group_id) do
    Repo.get_by(Recipient, id: id, group_id: group_id)
  end

  def delete(%Recipient{} = recipient), do: Repo.delete(recipient)

  def get_by_verification_token(token) do
    Repo.get_by(Recipient, verification_token: token)
  end

  def update(%Recipient{} = recipient, attrs) do
    recipient
    |> Recipient.changeset(attrs)
    |> Repo.update()
  end
end
