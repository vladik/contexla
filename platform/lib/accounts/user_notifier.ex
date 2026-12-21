defmodule Contexla.Platform.Accounts.UserNotifier do
  import Swoosh.Email

  alias Contexla.Platform.Mailer
  alias Contexla.Platform.System
  defp deliver(recipient, subject, body) do
    email =
      new()
      |> to(recipient)
      |> from({"Contexla", from_address()})
      |> subject(subject)
      |> text_body(body)

    with {:ok, _metadata} <- Mailer.deliver(email) do
      {:ok, email}
    end
  end

  defp from_address do
    System.get_setting("notification_from_email") || "noreply@example.com"
  end

  @doc """
  Deliver instructions to update a user email.
  """
  def deliver_update_email_instructions(user, url) do
    deliver(user.email, "Update email instructions", """

    ==============================

    Hi #{user.email},

    You can change your email by visiting the URL below:

    #{url}

    If you didn't request this change, please ignore this.

    ==============================
    """)
  end

end
