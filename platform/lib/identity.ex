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

  alias Contexla.Platform.Identity.{
    ApiTokens,
    Bookmarks,
    Notifier,
    PasswordResets,
    Preferences,
    User,
    SessionTokens,
    UserContext,
    Users
  }

  # --- User management (admin) ---

  def list_users, do: Users.list_all()

  def create_user(attrs), do: Users.create(attrs)

  def deactivate_user(%User{} = user) do
    with {:ok, _} = result <- Users.deactivate(user) do
      notify_authorization_changed(user.id)
      result
    end
  end

  def reactivate_user(%User{} = user), do: Users.reactivate(user)

  def update_user_name(%User{} = user, name), do: Users.update_name(user, name)

  def reset_user_password(%User{} = user, attrs), do: Users.reset_password(user, attrs)

  def update_user_role(%User{} = user, role) do
    with {:ok, _} = result <- Users.update_role(user, role) do
      notify_authorization_changed(user.id)
      result
    end
  end

  def subscribe_authorization_changes(%UserContext{user: %User{id: id}}) do
    Phoenix.PubSub.subscribe(Contexla.PubSub, "identity:authorization:#{id}")
  end

  defp notify_authorization_changed(id) do
    Phoenix.PubSub.broadcast(
      Contexla.PubSub,
      "identity:authorization:#{id}",
      :user_authorization_changed
    )
  end

  def transfer_ownership(%User{} = owner, %User{} = new_owner),
    do: Users.transfer_ownership(owner, new_owner)

  # --- User lookup ---

  def get_user_by_email(email) when is_binary(email), do: Users.get_by_email(email)

  def get_user_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    Users.get_by_email_and_password(email, password)
  end

  def get_user(id), do: Users.get(id)
  def get_user!(id), do: Users.get!(id)

  @doc "Refreshes the active user and role for a previously authenticated actor."
  def refresh_user_context(%UserContext{user: %User{id: id}}) when is_binary(id),
    do: active_user_context(id)

  def refresh_user_context(%UserContext{}), do: {:error, :unauthenticated}

  def get_first_admin, do: Users.get_first_admin()

  def bootstrap_admin(attrs) when is_map(attrs), do: Users.bootstrap_admin(attrs)

  @doc """
  Generates a password reset token for the user with the given email and delivers
  the reset link via email. Always returns `:ok` — even when the email is not
  registered — to prevent account enumeration.

  `url_fun` receives the encoded token and must return the full reset URL:

      Identity.request_password_reset(email, fn token ->
        url(~p"/users/reset-password/\#{token}")
      end)
  """
  def request_password_reset(email, url_fun) when is_binary(email) and is_function(url_fun, 1) do
    if user = Users.get_by_email(email) do
      token = PasswordResets.generate_token(user)
      Notifier.deliver_password_reset(user, url_fun.(token))
    end

    :ok
  end

  @doc "Returns the user for a valid, unexpired password reset token, or nil."
  def get_user_by_reset_token(token), do: PasswordResets.get_user_by_token(token)

  @doc """
  Resets the password using a valid token. Invalidates all existing sessions.
  Returns `{:ok, user}` or `{:error, :invalid_or_expired_token | changeset}`.
  """
  def reset_password_via_token(token, attrs), do: PasswordResets.consume_token(token, attrs)

  @doc """
  Resets the password for the user with the given email address.

  Sets `must_change_password: true` so the user is forced to choose a new
  password on next login. Intended for emergency recovery when no admin can
  log in. Can be called from a production release shell:

      bin/contexla eval 'Contexla.Platform.Identity.reset_password_by_email("admin@example.com", "new-temp-password")'
  """
  def reset_password_by_email(email, password) when is_binary(email) and is_binary(password),
    do: Users.reset_password_by_email(email, password)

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

  def create_api_token(%User{} = user, name, opts \\ []),
    do: ApiTokens.create(name, Keyword.put(opts, :scope, "user:#{user.id}"))

  def list_api_tokens(user_id), do: ApiTokens.list_for_scope("user:#{user_id}")

  def revoke_api_token(id, user_id), do: ApiTokens.delete_for_user(id, "user:#{user_id}")

  def verify_api_token(raw_token), do: ApiTokens.verify(raw_token)

  def api_token_exists?(id), do: ApiTokens.exists?(id)

  @doc """
  Resolves a UserContext from a verified ApiToken.

  For user-scoped tokens (`scope: "user:<id>"`), looks up the owning user.
  For platform-scoped tokens, resolves the first admin.
  Returns `{:ok, %UserContext{}}` or `{:error, :unauthenticated}`.
  """
  def context_for_api_token(%{scope: "user:" <> user_id}), do: active_user_context(user_id)

  def context_for_api_token(%{scope: "platform"}) do
    case Users.get_first_admin() do
      nil -> {:error, :unauthenticated}
      %{deactivated_at: ts} when not is_nil(ts) -> {:error, :unauthenticated}
      user -> {:ok, UserContext.for_user(user)}
    end
  end

  def context_for_api_token(_token), do: {:error, :unauthenticated}

  defp active_user_context(id) do
    case Users.get(id) do
      %User{deactivated_at: nil} = user -> {:ok, UserContext.for_user(user)}
      _ -> {:error, :unauthenticated}
    end
  end

  # --- User bookmarks ---

  def list_bookmarks(user_id), do: Bookmarks.list(user_id)
  def find_bookmark(user_id, url), do: Bookmarks.find(user_id, url)
  def add_bookmark(user_id, url, name), do: Bookmarks.add(user_id, url, name)
  def remove_bookmark(user_id, bookmark_id), do: Bookmarks.remove(user_id, bookmark_id)

  def rename_bookmark(user_id, bookmark_id, name),
    do: Bookmarks.rename(user_id, bookmark_id, name)

  def move_bookmark_up(user_id, bookmark_id), do: Bookmarks.move_up(user_id, bookmark_id)
  def move_bookmark_down(user_id, bookmark_id), do: Bookmarks.move_down(user_id, bookmark_id)
  def reorder_bookmarks(user_id, ordered_ids), do: Bookmarks.reorder(user_id, ordered_ids)

  # --- User preferences ---

  def get_user_preference(user_id, key, default \\ %{}),
    do: Preferences.get(user_id, key, default)

  def put_user_preference(user_id, key, value) when is_map(value),
    do: Preferences.put(user_id, key, value)
end
