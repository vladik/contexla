defmodule Contexla.Platform.Identity.ApiTokens do
  import Ecto.Query, warn: false

  alias Contexla.Platform.Identity.{ApiToken, User}
  alias Contexla.Platform.Repo

  def create(%User{} = user, name, opts \\ []) when is_binary(name) do
    {raw_token, record} = ApiToken.build(user, name, opts)

    case Repo.insert(record) do
      {:ok, stored} -> {:ok, raw_token, stored}
      {:error, reason} -> {:error, reason}
    end
  end

  def list_for_user(user_id) do
    ApiToken
    |> where([t], t.user_id == ^user_id and is_nil(t.revoked_at))
    |> order_by([t], desc: t.inserted_at)
    |> Repo.all()
  end

  def revoke(id, user_id) do
    now = DateTime.utc_now(:second)

    case Repo.get_by(ApiToken, id: id, user_id: user_id) do
      nil -> {:error, :not_found}
      token -> token |> ApiToken.changeset(%{revoked_at: now}) |> Repo.update()
    end
  end

  def verify(raw_token) when is_binary(raw_token) do
    with {:ok, hashed} <- ApiToken.hash_token(raw_token),
         token when not is_nil(token) <- Repo.get_by(ApiToken, token: hashed),
         :ok <- check_not_revoked(token),
         :ok <- check_not_expired(token),
         user when not is_nil(user) <- Repo.get(User, token.user_id),
         :ok <- check_not_deactivated(user),
         {:ok, _} <- touch_last_used(token) do
      {:ok, user}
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

  defp check_not_deactivated(%User{deactivated_at: nil}), do: :ok
  defp check_not_deactivated(_), do: {:error, :deactivated}

  defp touch_last_used(token) do
    token
    |> ApiToken.changeset(%{last_used_at: DateTime.utc_now(:second)})
    |> Repo.update()
  end
end
