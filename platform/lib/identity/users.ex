defmodule Contexla.Platform.Identity.Users do
  import Ecto.Query, warn: false

  alias Contexla.Platform.Identity.{User, SessionToken}
  alias Contexla.Platform.Repo

  def list_all do
    User
    |> order_by([u], asc: u.inserted_at)
    |> Repo.all()
  end

  def create(attrs) when is_map(attrs) do
    %User{}
    |> User.admin_create_changeset(attrs)
    |> Repo.insert()
  end

  def get_by_email(email) when is_binary(email) do
    Repo.get_by(User, email: email)
  end

  def get_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    user = Repo.get_by(User, email: email)
    if User.valid_password?(user, password), do: user
  end

  def get(id), do: Repo.get(User, id)
  def get!(id), do: Repo.get!(User, id)

  def get_first_admin do
    User
    |> where([u], u.role == :admin)
    |> limit(1)
    |> Repo.one()
  end

  def update_name(%User{} = user, name) do
    user |> User.admin_update_name_changeset(%{name: name}) |> Repo.update()
  end

  def reset_password(%User{} = user, attrs) do
    user
    |> User.admin_reset_password_changeset(attrs)
    |> Repo.update()
  end

  def update_role(%User{is_owner: true}, _role), do: {:error, :owner_protected}

  def update_role(%User{} = user, role) when role in [:admin, :operator] do
    user |> User.admin_update_role_changeset(role) |> Repo.update()
  end

  def update_role(_, _), do: {:error, :invalid_role}

  def deactivate(%User{is_owner: true}), do: {:error, :owner_protected}

  def deactivate(%User{} = user) do
    Repo.transact(fn ->
      with {:ok, user} <- Repo.update(User.deactivate_changeset(user)) do
        tokens = Repo.all_by(SessionToken, user_id: user.id)
        Repo.delete_all(from(t in SessionToken, where: t.user_id == ^user.id))
        {:ok, {user, tokens}}
      end
    end)
  end

  def reactivate(%User{} = user) do
    user |> User.reactivate_changeset() |> Repo.update()
  end

  def transfer_ownership(%User{is_owner: true} = owner, %User{} = new_owner) do
    Repo.transact(fn ->
      with {:ok, _} <- Repo.update(Ecto.Changeset.change(owner, is_owner: false)),
           {:ok, new_owner} <-
             Repo.update(Ecto.Changeset.change(new_owner, is_owner: true, role: :admin)) do
        {:ok, new_owner}
      end
    end)
  end

  def transfer_ownership(_, _), do: {:error, :not_owner}

  def reset_password_by_email(email, password) when is_binary(email) and is_binary(password) do
    case Repo.get_by(User, email: email) do
      nil -> {:error, :user_not_found}
      user -> reset_password(user, %{password: password, password_confirmation: password})
    end
  end

  def bootstrap_admin(attrs) when is_map(attrs) do
    if Repo.exists?(User) do
      {:error, :already_bootstrapped}
    else
      %User{}
      |> User.bootstrap_admin_changeset(attrs)
      |> Repo.insert()
    end
  end
end
