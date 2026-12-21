defmodule Contexla.Platform.Accounts.Users do
  import Ecto.Query, warn: false

  alias Contexla.Platform.Accounts.User
  alias Contexla.Platform.Repo

  def get_by_email(email) when is_binary(email) do
    Repo.get_by(User, email: email)
  end

  def get_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    user = Repo.get_by(User, email: email)
    if User.valid_password?(user, password), do: user
  end

  def get!(id), do: Repo.get!(User, id)

  def register(attrs) do
    %User{}
    |> User.email_changeset(attrs)
    |> Repo.insert()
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

  def exists?, do: Repo.exists?(User)
end
