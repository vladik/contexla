defmodule Contexla.Platform.Api.Tokens do
  @moduledoc "Persistence layer for API tokens."

  import Ecto.Query

  alias Contexla.Platform.Api.Token
  alias Contexla.Platform.Repo

  @token_prefix "ctx_"

  @doc """
  Generates a new API token. Returns `{:ok, raw_token, token}` where
  `raw_token` is shown to the user exactly once.
  """
  def create(name, opts \\ []) do
    raw_token = @token_prefix <> Base.encode16(:crypto.strong_rand_bytes(32), case: :lower)
    prefix = String.slice(raw_token, 0, 12)
    scope = Keyword.get(opts, :scope, "platform")
    instance_id = Keyword.get(opts, :instance_id)

    attrs = %{
      name: name,
      token_hash: hash(raw_token),
      token_prefix: prefix,
      scope: scope,
      instance_id: instance_id
    }

    case %Token{} |> Token.changeset(attrs) |> Repo.insert() do
      {:ok, token} -> {:ok, raw_token, token}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Looks up a token by its raw value. Updates last_used_at on success."
  def authenticate(raw_token) do
    case Repo.get_by(Token, token_hash: hash(raw_token)) do
      nil ->
        {:error, :unauthorized}

      token ->
        Repo.update_all(
          from(t in Token, where: t.id == ^token.id),
          set: [last_used_at: DateTime.utc_now(:second)]
        )

        {:ok, token}
    end
  end

  def list_all do
    Token
    |> order_by([t], desc: t.inserted_at)
    |> Repo.all()
  end

  def revoke(id) do
    case Repo.get(Token, id) do
      nil -> {:error, :not_found}
      token -> Repo.delete(token)
    end
  end

  defp hash(raw_token) do
    :crypto.hash(:sha256, raw_token) |> Base.encode16(case: :lower)
  end
end
