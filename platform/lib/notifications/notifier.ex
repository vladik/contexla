defmodule Contexla.Platform.Notifications.Notifier do
  import Swoosh.Email

  alias Contexla.Platform.Mailer
  alias Contexla.Platform.System

  def deliver(address, subject, body) do
    email =
      new()
      |> to(address)
      |> from({"Contexla", from_address()})
      |> subject(subject)
      |> text_body(body)

    case Mailer.deliver(email) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, inspect(reason)}
    end
  end

  defp from_address do
    System.get_setting("notification_from_email") || "noreply@example.com"
  end
end
