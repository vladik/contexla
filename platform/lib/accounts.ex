defmodule Contexla.Platform.Accounts do
  @moduledoc """
  Manages users, authentication, and API access for the platform.

  ## Users
  Users are managed by administrators. Each user has a role (`:admin` or
  `:operator`) and an `is_owner` flag. The owner is the bootstrap administrator
  — they cannot be deleted, and ownership can be transferred in a single
  transaction. New users are created with a temporary password and must change
  it on first login (`must_change_password`).

  ## Authentication
  - Password — all users authenticate with email and password.
  - Session tokens — stored in `users_tokens`, valid for 14 days, invalidated
    on password change or explicit logout.

  ## Sudo mode
  Sensitive operations (email/password change, API token management) require
  recent authentication. `sudo_mode?/2` checks whether the session was
  established within the last 20 minutes (configurable via the minutes argument).

  ## API tokens
  Long-lived tokens for machine-to-machine access. Stored hashed with a `ctx_`
  prefix for easy identification. Support optional expiry and explicit revocation.
  Last-used timestamp is updated on every successful verification.

  ## UserContext
  `Accounts.UserContext` carries the authenticated caller through the platform.
  Every domain function that requires authentication accepts a `%UserContext{}`
  and pattern matches on `%UserContext{user: %User{}}` to enforce a real
  authenticated user is present before the function runs.
  """

  alias Contexla.Platform.Accounts.{ApiTokens, User, UserTokens, Users}
  alias Contexla.Platform.Accounts.UserNotifier

  def list_users, do: Users.list_all()
  def create_user(attrs), do: Users.create(attrs)

  def delete_user(%User{} = user), do: Users.delete(user)

  def transfer_ownership(%User{} = owner, %User{} = new_owner),
    do: Users.transfer_ownership(owner, new_owner)

  def get_user_by_email(email) when is_binary(email), do: Users.get_by_email(email)

  def get_user_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    Users.get_by_email_and_password(email, password)
  end

  def get_user!(id), do: Users.get!(id)

  def bootstrap_admin(attrs) when is_map(attrs), do: Users.bootstrap_admin(attrs)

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
    |> User.clear_must_change_password()
    |> UserTokens.update_user_and_delete_tokens()
  end

  def generate_user_session_token(user), do: UserTokens.insert_session(user)

  def get_user_by_session_token(token), do: UserTokens.get_by_session_token(token)

  def deliver_user_update_email_instructions(%User{} = user, current_email, update_email_url_fun)
      when is_function(update_email_url_fun, 1) do
    encoded_token = UserTokens.insert_email_token(user, "change:#{current_email}")
    UserNotifier.deliver_update_email_instructions(user, update_email_url_fun.(encoded_token))
  end

  def delete_user_session_token(token), do: UserTokens.delete_session(token)

  def create_api_token(%User{} = user, name, opts \\ []), do: ApiTokens.create(user, name, opts)
  def list_api_tokens(user_id), do: ApiTokens.list_for_user(user_id)
  def revoke_api_token(id, user_id), do: ApiTokens.revoke(id, user_id)
  def verify_api_token(raw_token), do: ApiTokens.verify(raw_token)
end
