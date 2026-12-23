defmodule Contexla.Platform.Identity.PasswordResets do
  import Ecto.Query

  alias Contexla.Platform.Identity.{User, SessionToken, SessionTokens}
  alias Contexla.Platform.Repo

  @token_validity_in_minutes 60

  def generate_token(%User{} = user) do
    token = :crypto.strong_rand_bytes(32)
    Repo.insert!(%SessionToken{token: token, context: "password_reset", user_id: user.id})
    Base.url_encode64(token, padding: false)
  end

  def get_user_by_token(encoded) do
    with {:ok, token} <- Base.url_decode64(encoded, padding: false) do
      from(t in SessionToken,
        join: user in assoc(t, :user),
        where: t.token == ^token and t.context == "password_reset",
        where: t.inserted_at > ago(@token_validity_in_minutes, "minute"),
        where: is_nil(user.deactivated_at),
        select: user
      )
      |> Repo.one()
    else
      _ -> nil
    end
  end

  def consume_token(encoded, attrs) do
    case get_user_by_token(encoded) do
      nil ->
        {:error, :invalid_or_expired_token}

      user ->
        changeset =
          user
          |> User.password_changeset(attrs)
          |> User.clear_must_change_password()

        case SessionTokens.update_user_and_delete_tokens(changeset) do
          {:ok, {updated_user, _tokens}} -> {:ok, updated_user}
          {:error, reason} -> {:error, reason}
        end
    end
  end
end
