defmodule Contexla.Platform.Applications.Memberships do
  import Ecto.Query

  alias Contexla.Platform.Identity.User
  alias Contexla.Platform.Applications.{Instance, Membership}
  alias Contexla.Platform.Repo

  def list_for_instance(instance_id) do
    Membership
    |> where([m], m.application_instance_id == ^instance_id)
    |> preload(:user)
    |> order_by([m], asc: m.inserted_at)
    |> Repo.all()
  end

  def instance_ids_for_user(user_id) do
    Membership
    |> where([m], m.user_id == ^user_id)
    |> select([m], m.application_instance_id)
    |> Repo.all()
  end

  def invite(instance_id, email, role) when is_binary(email) and is_binary(role) do
    with {:ok, role_atom} <- cast_role(role),
         user when not is_nil(user) <- Repo.get_by(User, email: email) do
      %Membership{}
      |> Membership.changeset(%{
        application_instance_id: instance_id,
        user_id: user.id,
        role: role_atom
      })
      |> Repo.insert(
        on_conflict: {:replace, [:role]},
        conflict_target: [:application_instance_id, :user_id]
      )
    else
      nil -> {:error, :user_not_found}
      {:error, _} = err -> err
    end
  end

  def add_owner(instance_id, user_id) do
    %Membership{}
    |> Membership.changeset(%{
      application_instance_id: instance_id,
      user_id: user_id,
      role: :owner
    })
    |> Repo.insert()
  end

  def update_role(membership_id, instance_id, new_role) when is_binary(new_role) do
    with {:ok, role_atom} <- cast_role(new_role),
         membership when not is_nil(membership) <-
           Repo.get_by(Membership,
             id: membership_id,
             application_instance_id: instance_id
           ) do
      membership
      |> Membership.changeset(%{role: role_atom})
      |> Repo.update()
    else
      nil -> {:error, :not_found}
      err -> err
    end
  end

  def remove(membership_id, instance_id) do
    case Repo.get_by(Membership,
           id: membership_id,
           application_instance_id: instance_id
         ) do
      nil -> {:error, :not_found}
      membership -> Repo.delete(membership)
    end
  end

  def role_for(%User{role: :admin}, _instance_id), do: :owner

  def role_for(%User{id: user_id}, instance_id) do
    Membership
    |> where([m], m.application_instance_id == ^instance_id and m.user_id == ^user_id)
    |> select([m], m.role)
    |> Repo.one()
  end

  def member?(%User{role: :admin}, _instance_id), do: true

  def member?(%User{id: user_id}, instance_id) do
    Membership
    |> where([m], m.application_instance_id == ^instance_id and m.user_id == ^user_id)
    |> Repo.exists?()
  end

  def require_role(user, instance_id, allowed_roles) do
    if role_for(user, instance_id) in allowed_roles, do: :ok, else: {:error, :forbidden}
  end

  def accessible_instance_ids(%User{role: :admin}) do
    Instance
    |> select([i], i.id)
    |> Repo.all()
  end

  def accessible_instance_ids(%User{id: user_id}) do
    instance_ids_for_user(user_id)
  end

  defp cast_role(role) when is_binary(role) do
    case role do
      "owner" -> {:ok, :owner}
      "editor" -> {:ok, :editor}
      "viewer" -> {:ok, :viewer}
      _ -> {:error, :invalid_role}
    end
  end
end
