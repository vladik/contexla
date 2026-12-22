defmodule Contexla.Platform.Identity.SessionTokens do
  import Ecto.Query

  alias Contexla.Platform.Identity.{User, SessionToken}
  alias Contexla.Platform.Repo

  def insert_session(user) do
    {token, user_token} = SessionToken.build_session_token(user)
    Repo.insert!(user_token)
    token
  end

  def get_by_session_token(token) do
    token |> SessionToken.verify_session_token_query() |> Repo.one()
  end

  def delete_session(token) do
    Repo.delete_all(from(SessionToken, where: [token: ^token, context: "session"]))
    :ok
  end

  def update_user_and_delete_tokens(changeset) do
    Repo.transact(fn ->
      with {:ok, user} <- Repo.update(changeset) do
        tokens_to_expire = Repo.all_by(SessionToken, user_id: user.id)
        Repo.delete_all(from(t in SessionToken, where: t.user_id == ^user.id))
        {:ok, {user, tokens_to_expire}}
      end
    end)
  end
end
