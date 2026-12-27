defmodule Contexla.Platform.Identity.Notifier do
  require Logger

  import Swoosh.Email

  alias Contexla.Platform.Mailer
  alias Contexla.Platform.System

  def deliver_password_reset(user, url) do
    name = user.name || user.email

    email =
      new()
      |> to(user.email)
      |> from({"Contexla", from_address()})
      |> subject("Reset your Contexla password")
      |> text_body("""
      Hi #{name},

      Someone requested a password reset for your Contexla account.

      Click the link below to set a new password. The link expires in 60 minutes.

      #{url}

      If you did not request this, you can safely ignore this email.
      Your password will not change until you follow the link above.
      """)

    case Mailer.deliver(email) do
      {:ok, _} ->
        :ok

      {:error, reason} ->
        Logger.error("failed to deliver password reset email",
          email: user.email,
          reason: inspect(reason)
        )

        {:error, :delivery_failed}
    end
  end

  defp from_address do
    case System.get_setting("notification_from_email") do
      nil ->
        Logger.warning(
          "notification_from_email not configured — password reset email may not deliver"
        )

        "noreply@example.com"

      address ->
        address
    end
  end
end
