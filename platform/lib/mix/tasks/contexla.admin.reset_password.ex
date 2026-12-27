defmodule Mix.Tasks.Contexla.Admin.ResetPassword do
  @shortdoc "Resets the password for a Contexla user by email"

  @moduledoc """
  Resets the password for a user identified by email address.

  The user is required to change the password on next login.

      CONTEXLA_ADMIN_EMAIL=admin@example.com \\
      CONTEXLA_ADMIN_PASSWORD='new-temp-password' \\
      mix contexla.admin.reset_password

  ## Production (Elixir release — no mix available)

  Use the release eval command instead:

      CONTEXLA_ADMIN_EMAIL=admin@example.com \\
      CONTEXLA_ADMIN_PASSWORD='new-temp-password' \\
      bin/contexla eval '
        email = System.fetch_env!("CONTEXLA_ADMIN_EMAIL")
        pass  = System.fetch_env!("CONTEXLA_ADMIN_PASSWORD")
        IO.inspect(Contexla.Platform.Identity.reset_password_by_email(email, pass))
      '
  """

  use Mix.Task

  @requirements ["app.start"]

  @impl Mix.Task
  def run(_args) do
    email = fetch_env!("CONTEXLA_ADMIN_EMAIL")
    password = fetch_env!("CONTEXLA_ADMIN_PASSWORD")

    case Contexla.Platform.Identity.reset_password_by_email(email, password) do
      {:ok, user} ->
        Mix.shell().info(
          "Password reset for #{user.email}. User must change password on next login."
        )

      {:error, :user_not_found} ->
        Mix.raise("No user found with email #{email}")

      {:error, changeset} ->
        errors =
          Ecto.Changeset.traverse_errors(changeset, fn {message, options} ->
            Enum.reduce(options, message, fn {key, value}, rendered ->
              String.replace(rendered, "%{#{key}}", to_string(value))
            end)
          end)

        Mix.raise("Password reset failed: #{inspect(errors)}")
    end
  end

  defp fetch_env!(name) do
    case System.fetch_env(name) do
      {:ok, value} when value != "" -> value
      _missing -> Mix.raise("#{name} is required")
    end
  end
end
