defmodule Contexla.Platform.Accounts.ApiTokens do
  import Ecto.Query

  alias Contexla.Platform.Accounts.{ApiToken, User}
  alias Contexla.Platform.Repo

  @doc """
  Creates a new API token for a user.

  Returns `{:ok, raw_token, record}` — `raw_token` is shown to the user exactly once.
  Accepts `expires_at: %DateTime{}` in opts.
  """
  def create(%User{} = user, name, opts \\ []) when is_binary(name) do
    {raw_token, record} = ApiToken.build(user, name, opts)

    case Repo.insert(record) do
      {:ok, stored} -> {:ok, raw_token, stored}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Lists all active (non-revoked) API tokens for a user, newest first."
  def list_for_user(user_id) do
    ApiToken
    |> where([t], t.user_id == ^user_id and is_nil(t.revoked_at))
    |> order_by([t], desc: t.inserted_at)
    |> Repo.all()
  end

  @doc "Revokes a token by ID, scoped to the given user."
  def revoke(id, user_id) do
    now = DateTime.utc_now(:second)

    case Repo.get_by(ApiToken, id: id, user_id: user_id) do
      nil -> {:error, :not_found}
      token -> token |> ApiToken.changeset(%{revoked_at: now}) |> Repo.update()
    end
  end

  @doc """
  Verifies a raw API token string.

  Returns `{:ok, user}` if valid, not revoked, and not expired.
  Touches `last_used_at` on success.
  """
  def verify(raw_token) when is_binary(raw_token) do
    with {:ok, hashed} <- ApiToken.hash_token(raw_token),
         token when not is_nil(token) <- Repo.get_by(ApiToken, token: hashed),
         :ok <- check_not_revoked(token),
         :ok <- check_not_expired(token),
         {:ok, _} <- touch_last_used(token) do
      {:ok, Repo.get!(Contexla.Platform.Accounts.User, token.user_id)}
    else
      :error -> {:error, :invalid_token}
      nil -> {:error, :invalid_token}
      {:error, reason} -> {:error, reason}
    end
  end

  def verify(_), do: {:error, :invalid_token}

  defp check_not_revoked(%ApiToken{revoked_at: nil}), do: :ok
  defp check_not_revoked(_), do: {:error, :revoked}

  defp check_not_expired(%ApiToken{expires_at: nil}), do: :ok

  defp check_not_expired(%ApiToken{expires_at: expires_at}) do
    if DateTime.compare(DateTime.utc_now(), expires_at) == :lt do
      :ok
    else
      {:error, :expired}
    end
  end

  defp touch_last_used(token) do
    token
    |> ApiToken.changeset(%{last_used_at: DateTime.utc_now(:second)})
    |> Repo.update()
  end
end
