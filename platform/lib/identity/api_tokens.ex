defmodule Contexla.Platform.Identity.ApiTokens do
  import Ecto.Query, warn: false

  alias Contexla.Platform.Identity.ApiToken
  alias Contexla.Platform.Repo

  def create(name, opts \\ []) when is_binary(name) do
    {raw_token, record} = ApiToken.build(name, opts)

    case Repo.insert(record) do
      {:ok, stored} -> {:ok, raw_token, stored}
      {:error, reason} -> {:error, reason}
    end
  end

  def list_for_scope(scope, instance_id \\ nil) do
    ApiToken
    |> where([t], t.scope == ^scope)
    |> then(fn q ->
      if instance_id, do: where(q, [t], t.instance_id == ^instance_id), else: q
    end)
    |> order_by([t], desc: t.inserted_at)
    |> Repo.all()
  end

  def delete(id) do
    case Repo.get(ApiToken, id) do
      nil -> {:error, :not_found}
      token -> Repo.delete(token)
    end
  end

  def delete_for_user(id, scope) do
    case Repo.get(ApiToken, id) do
      nil -> {:error, :not_found}
      %{scope: ^scope} = token -> Repo.delete(token)
      _ -> {:error, :unauthorized}
    end
  end

  def verify(raw_token) when is_binary(raw_token) do
    with {:ok, hashed} <- ApiToken.hash_token(raw_token),
         token when not is_nil(token) <- Repo.get_by(ApiToken, token_hash: hashed),
         {:ok, _} <- touch_last_used(token) do
      {:ok, token}
    else
      :error -> {:error, :invalid_token}
      nil -> {:error, :invalid_token}
      {:error, reason} -> {:error, reason}
    end
  end

  def verify(_), do: {:error, :invalid_token}

  def exists?(id), do: not is_nil(Repo.get(ApiToken, id))

  defp touch_last_used(token) do
    token
    |> ApiToken.changeset(%{last_used_at: DateTime.utc_now(:second)})
    |> Repo.update()
  end
end
