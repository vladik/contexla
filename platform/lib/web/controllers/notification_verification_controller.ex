defmodule Contexla.Platform.Web.NotificationVerificationController do
  use Contexla.Platform.Web, :controller

  alias Contexla.Platform.Notifications

  def verify(conn, %{"token" => token}) do
    case Notifications.verify_recipient(token) do
      {:ok, _recipient} ->
        conn
        |> put_flash(:info, "Your notification subscription has been confirmed.")
        |> redirect(to: "/")

      {:error, _} ->
        conn
        |> put_flash(:error, "This confirmation link is invalid or has already been used.")
        |> redirect(to: "/")
    end
  end
end
