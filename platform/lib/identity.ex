defmodule Contexla.Platform.Identity do
  @moduledoc """
  Manages users, authentication, and API access for the platform.

  ## Users
  Users are managed by administrators. Each user has a role (`:admin` or
  `:operator`) and an `is_owner` flag. The owner is the bootstrap administrator
  — they cannot be deleted or deactivated, and ownership can be transferred in
  a single atomic transaction. New users are created with a temporary password
  and must change it on first login (`must_change_password`).

  Deactivated users cannot log in and all their active sessions are immediately
  invalidated. Deactivation is reversible; hard delete is only possible for
  users who have no associated records.

  ## Authentication
  - Password — all users authenticate with email and password.
  - Session tokens — stored in `session_tokens`, valid for 14 days, invalidated
    on password change, deactivation, or explicit logout.

  ## Sudo mode
  Sensitive operations (password change, API token management) require recent
  authentication. `sudo_mode?/2` checks whether the session was established
  within the last 20 minutes (configurable via the minutes argument).

  ## API tokens
  Long-lived tokens for machine-to-machine access. Stored hashed with a `ctx_`
  prefix for easy identification. Support optional expiry and explicit revocation.
  Last-used timestamp is updated on every successful verification.

  ## UserContext
  `Identity.UserContext` carries the authenticated caller through the platform.
  Every domain function that requires authentication accepts a `%UserContext{}`
  and pattern matches on `%UserContext{user: %User{}}` to enforce a real
  authenticated user is present before the function runs.
  """

  alias Contexla.Platform.Identity.{ApiTokens, User, SessionTokens, Users}

  # --- User management (admin) ---

  def list_users, do: Users.list_all()

  def create_user(attrs), do: Users.create(attrs)

  def deactivate_user(%User{} = user), do: Users.deactivate(user)

  def reactivate_user(%User{} = user), do: Users.reactivate(user)

  def update_user_name(%User{} = user, name), do: Users.update_name(user, name)

  def reset_user_password(%User{} = user, attrs), do: Users.reset_password(user, attrs)

  def update_user_role(%User{} = user, role), do: Users.update_role(user, role)

  def transfer_ownership(%User{} = owner, %User{} = new_owner),
    do: Users.transfer_ownership(owner, new_owner)

  # --- User lookup ---

  def get_user_by_email(email) when is_binary(email), do: Users.get_by_email(email)

  def get_user_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    Users.get_by_email_and_password(email, password)
  end

  def get_user!(id), do: Users.get!(id)

  def get_first_admin, do: Users.get_first_admin()

  def bootstrap_admin(attrs) when is_map(attrs), do: Users.bootstrap_admin(attrs)

  # --- Sudo mode ---

  def sudo_mode?(user, minutes \\ -20)

  def sudo_mode?(%User{authenticated_at: ts}, minutes) when is_struct(ts, DateTime) do
    DateTime.after?(ts, DateTime.utc_now() |> DateTime.add(minutes, :minute))
  end

  def sudo_mode?(_user, _minutes), do: false

  # --- Self-service password change ---

  def change_user_password(user, attrs \\ %{}, opts \\ []) do
    User.password_changeset(user, attrs, opts)
  end

  def update_user_password(user, attrs) do
    user
    |> User.password_changeset(attrs)
    |> User.clear_must_change_password()
    |> SessionTokens.update_user_and_delete_tokens()
  end

  # --- Session tokens ---

  def generate_user_session_token(user), do: SessionTokens.insert_session(user)

  def get_user_by_session_token(token), do: SessionTokens.get_by_session_token(token)

  def delete_user_session_token(token), do: SessionTokens.delete_session(token)

  # --- API tokens ---

  def create_api_token(%User{} = user, name, opts \\ []), do: ApiTokens.create(user, name, opts)
  def list_api_tokens(user_id), do: ApiTokens.list_for_user(user_id)
  def revoke_api_token(id, user_id), do: ApiTokens.revoke(id, user_id)
  def verify_api_token(raw_token), do: ApiTokens.verify(raw_token)
end
