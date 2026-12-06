defmodule Contexla.Platform.Web.OAuthController do
  use Contexla.Platform.Web, :controller

  alias Contexla.Platform.Connections.OAuth

  @doc """
  Handles the OAuth2 provider callback.

  Validates the state parameter, exchanges the authorization code for tokens,
  stores them on the connection, and broadcasts an `:oauth_complete` event via
  PubSub so the originating LiveView can update without a page reload.
  """
  def callback(conn, %{"code" => code, "state" => state}) do
    redirect_uri = url(~p"/oauth2/callback")

    case OAuth.exchange_code(code, state, redirect_uri) do
      {:ok, connection} ->
        Phoenix.PubSub.broadcast(
          Contexla.PubSub,
          "oauth:#{connection.id}",
          :oauth_complete
        )

        conn
        |> put_flash(:info, "Authorization successful.")
        |> redirect(to: ~p"/connections")

      {:error, :not_found} ->
        conn
        |> put_flash(:error, "Authorization request expired or invalid. Please try again.")
        |> redirect(to: ~p"/connections")

      {:error, reason} ->
        require Logger
        Logger.warning("OAuth callback failed: #{inspect(reason)}")

        conn
        |> put_flash(:error, "Authorization failed. Please try again.")
        |> redirect(to: ~p"/connections")
    end
  end

  def callback(conn, %{"error" => error, "error_description" => description}) do
    require Logger
    Logger.warning("OAuth provider returned error: #{error} — #{description}")

    conn
    |> put_flash(:error, "Authorization denied: #{description}")
    |> redirect(to: ~p"/connections")
  end

  def callback(conn, %{"error" => error}) do
    conn
    |> put_flash(:error, "Authorization denied: #{error}")
    |> redirect(to: ~p"/connections")
  end
end
