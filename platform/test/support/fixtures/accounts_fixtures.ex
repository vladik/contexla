defmodule Contexla.Platform.Test.Support.Fixtures.AccountsFixtures do
  @moduledoc """
  Test helpers for creating entities via the `Contexla.Platform.Identity` context.
  """

  import Ecto.Query

  alias Contexla.Platform.Identity
  alias Contexla.Platform.Identity.{SessionToken, UserContext}

  def unique_user_email, do: "user#{System.unique_integer()}@example.com"
  def valid_user_password, do: "hello world!"

  def valid_user_attributes(attrs \\ %{}) do
    Enum.into(attrs, %{
      email: unique_user_email(),
      name: "Test User",
      password: valid_user_password()
    })
  end

  def user_fixture(attrs \\ %{}) do
    {:ok, user} =
      attrs
      |> valid_user_attributes()
      |> Identity.create_user()

    user
    |> Ecto.Changeset.change(must_change_password: false)
    |> Contexla.Platform.Repo.update!()
  end

  def admin_fixture(attrs \\ %{}) do
    user = user_fixture(attrs)

    user
    |> Ecto.Changeset.change(role: :admin)
    |> Contexla.Platform.Repo.update!()
  end

  def user_scope_fixture do
    user = user_fixture()
    user_context_fixture(user)
  end

  def user_context_fixture(user) do
    UserContext.for_user(user)
  end

  def set_password(user) do
    {:ok, {user, _expired_tokens}} =
      Identity.update_user_password(user, %{password: valid_user_password()})

    user
  end

  def override_token_authenticated_at(token, authenticated_at) when is_binary(token) do
    Contexla.Platform.Repo.update_all(
      from(t in SessionToken, where: t.token == ^token),
      set: [authenticated_at: authenticated_at]
    )
  end

  def offset_user_token(token, amount_to_add, unit) do
    dt = DateTime.add(DateTime.utc_now(:second), amount_to_add, unit)

    Contexla.Platform.Repo.update_all(
      from(ut in SessionToken, where: ut.token == ^token),
      set: [inserted_at: dt, authenticated_at: dt]
    )
  end
end
