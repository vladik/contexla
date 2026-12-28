defmodule Contexla.Setup.Wizard do
  @moduledoc "Interactive terminal installation wizard."

  def run do
    IO.puts("\nContextla Setup Wizard\n")
    config = collect_config()
    IO.puts("\nValidating infrastructure...")

    case Contexla.Setup.validate(config) do
      {:ok, _} ->
        IO.puts("Infrastructure validated.")
        provision = IO.gets("Provision S3 bucket now? [Y/n]: ") |> String.trim()

        if String.downcase(provision) in ["", "y"] do
          case Contexla.Setup.provision_storage(config) do
            :ok -> IO.puts("Storage bucket ready.")
            {:error, reason} -> IO.puts("Bucket provisioning failed: #{inspect(reason)}")
          end
        end

        IO.puts("\nSetup complete. Start the platform with the configured environment variables.")
        :ok

      {:error, errors} ->
        IO.puts("Validation failed:")

        Enum.each(errors, fn {component, reason} ->
          IO.puts("  #{component}: #{inspect(reason)}")
        end)

        {:error, :validation_failed}
    end
  end

  defp collect_config do
    %{
      database_url: prompt_with_env("DATABASE_URL", "PostgreSQL URL (ecto://user:pass@host/db)"),
      artifacts_endpoint: prompt_with_env("CONTEXLA_ARTIFACTS_ENDPOINT", "S3 endpoint URL"),
      artifacts_bucket: prompt_with_env("CONTEXLA_ARTIFACTS_BUCKET", "S3 bucket name"),
      artifacts_region:
        prompt_with_env("CONTEXLA_ARTIFACTS_REGION", "S3 region [us-east-1]")
        |> then(&if(&1 == "", do: "us-east-1", else: &1)),
      artifacts_access_key_id:
        prompt_with_env("CONTEXLA_ARTIFACTS_ACCESS_KEY_ID", "Access key ID"),
      artifacts_secret_access_key:
        prompt_with_env("CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY", "Secret access key")
    }
  end

  defp prompt_with_env(env_key, label) do
    case System.get_env(env_key) do
      nil ->
        IO.gets("  #{label}: ") |> String.trim()

      val ->
        IO.puts("  #{label}: [from environment]")
        val
    end
  end
end
