defmodule Contexla.Platform.Accounts do
  @moduledoc "The Accounts context."

  alias Contexla.Platform.Accounts.{ApiTokens, User, UserTokens, Users}
  alias Contexla.Platform.Accounts.UserNotifier

  ## Database getters

  def get_user_by_email(email) when is_binary(email), do: Users.get_by_email(email)

  def get_user_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    Users.get_by_email_and_password(email, password)
  end

  def get_user!(id), do: Users.get!(id)

  ## User registration

  def register_user(attrs), do: Users.register(attrs)

  def bootstrap_admin(attrs) when is_map(attrs), do: Users.bootstrap_admin(attrs)

  ## Settings

  def sudo_mode?(user, minutes \\ -20)

  def sudo_mode?(%User{authenticated_at: ts}, minutes) when is_struct(ts, DateTime) do
    DateTime.after?(ts, DateTime.utc_now() |> DateTime.add(minutes, :minute))
  end

  def sudo_mode?(_user, _minutes), do: false

  def change_user_email(user, attrs \\ %{}, opts \\ []) do
    User.email_changeset(user, attrs, opts)
  end

  def update_user_email(user, token), do: UserTokens.update_user_email(user, token)

  def change_user_password(user, attrs \\ %{}, opts \\ []) do
    User.password_changeset(user, attrs, opts)
  end

  def update_user_password(user, attrs) do
    user
    |> User.password_changeset(attrs)
    |> Ecto.Changeset.put_change(:must_change_password, false)
    |> UserTokens.update_user_and_delete_tokens()
  end

  ## Session

  def generate_user_session_token(user), do: UserTokens.insert_session(user)

  def get_user_by_session_token(token), do: UserTokens.get_by_session_token(token)

  def get_user_by_magic_link_token(token), do: UserTokens.get_by_magic_link_token(token)

  def login_user_by_magic_link(token), do: UserTokens.login_by_magic_link(token)

  def deliver_user_update_email_instructions(%User{} = user, current_email, update_email_url_fun)
      when is_function(update_email_url_fun, 1) do
    encoded_token = UserTokens.insert_email_token(user, "change:#{current_email}")
    UserNotifier.deliver_update_email_instructions(user, update_email_url_fun.(encoded_token))
  end

  def deliver_login_instructions(%User{} = user, magic_link_url_fun)
      when is_function(magic_link_url_fun, 1) do
    encoded_token = UserTokens.insert_email_token(user, "login")
    UserNotifier.deliver_login_instructions(user, magic_link_url_fun.(encoded_token))
  end

  def delete_user_session_token(token), do: UserTokens.delete_session(token)

  ## API tokens

  def create_api_token(%User{} = user, name, opts \\ []), do: ApiTokens.create(user, name, opts)
  def list_api_tokens(user_id), do: ApiTokens.list_for_user(user_id)
  def revoke_api_token(id, user_id), do: ApiTokens.revoke(id, user_id)
  def verify_api_token(raw_token), do: ApiTokens.verify(raw_token)
end
