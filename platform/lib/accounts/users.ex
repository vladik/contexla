defmodule Contexla.Platform.Accounts.Users do
  import Ecto.Query, warn: false

  alias Contexla.Platform.Accounts.User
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

  def transfer_ownership(%User{is_owner: true} = owner, %User{} = new_owner) do
    Repo.transact(fn ->
      with {:ok, _} <- Repo.update(Ecto.Changeset.change(owner, is_owner: false)),
           {:ok, new_owner} <- Repo.update(Ecto.Changeset.change(new_owner, is_owner: true, role: :admin)) do
        {:ok, new_owner}
      end
    end)
  end

  def transfer_ownership(_, _), do: {:error, :not_owner}

  def delete(%User{is_owner: true}), do: {:error, :owner_protected}

  def delete(%User{role: :admin} = user) do
    admin_count = Repo.aggregate(from(u in User, where: u.role == :admin), :count)

    if admin_count <= 1 do
      {:error, :last_admin}
    else
      Repo.delete(user)
    end
  end

  def delete(%User{} = user), do: Repo.delete(user)

  def get_by_email(email) when is_binary(email) do
    Repo.get_by(User, email: email)
  end

  def get_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    user = Repo.get_by(User, email: email)
    if User.valid_password?(user, password), do: user
  end

  def get!(id), do: Repo.get!(User, id)

  def bootstrap_admin(attrs) when is_map(attrs) do
    if Repo.exists?(User) do
      {:error, :already_bootstrapped}
    else
      %User{}
      |> User.bootstrap_admin_changeset(attrs)
      |> Repo.insert()
    end
  end

  def exists?, do: Repo.exists?(User)
end
