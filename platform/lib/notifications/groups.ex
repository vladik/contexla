defmodule Contexla.Platform.Notifications.Groups do
  import Ecto.Query, warn: false

  alias Contexla.Platform.Notifications.Group
  alias Contexla.Platform.Repo

  def list_all do
    Group
    |> order_by([g], asc: g.name)
    |> Repo.all()
  end

  def list_for_select do
    Group
    |> order_by([g], asc: g.name)
    |> select([g], {g.name, g.id})
    |> Repo.all()
  end

  def insert(attrs) do
    %Group{}
    |> Group.changeset(attrs)
    |> Repo.insert()
  end

  def update(%Group{} = group, attrs) do
    group
    |> Group.changeset(attrs)
    |> Repo.update()
  end

  def delete(%Group{} = group), do: Repo.delete(group)

  def get(id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %Group{} = group <- Repo.get(Group, uuid) do
      {:ok, group}
    else
      _ -> {:error, :not_found}
    end
  end
end
