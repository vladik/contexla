defmodule Contexla.Setup do
  @moduledoc """
  Installation and infrastructure validation for Contexla.

  Run before starting the platform to verify PostgreSQL and S3 connectivity,
  provision the storage bucket, and generate security keys.

  ## Non-interactive (automated deployment)

  Set all required environment variables and run:

      mix run -e "Contexla.Setup.validate()"

  ## Interactive wizard

      mix run -e "Contexla.Setup.run_wizard()"

  The wizard collects missing values interactively; env vars take precedence.

  The platform itself does not provision infrastructure at startup. Run Setup
  once per new installation or when joining an existing cluster.
  """

  def run_wizard, do: Contexla.Setup.Wizard.run()

  def validate(config \\ %{}) do
    config = Map.merge(config_from_env(), config)

    results = [
      {:postgresql, Contexla.Setup.Validate.check_postgresql(config)},
      {:s3, Contexla.Setup.Validate.check_s3(config)}
    ]

    errors = for {k, {:error, reason}} <- results, do: {k, reason}
    if errors == [], do: {:ok, Enum.map(results, fn {k, _} -> k end)}, else: {:error, errors}
  end

  def provision_storage(config \\ %{}) do
    config = Map.merge(config_from_env(), config)
    Contexla.Setup.Validate.ensure_bucket(config)
  end

  defp config_from_env do
    %{
      database_url: System.get_env("DATABASE_URL"),
      artifacts_endpoint: System.get_env("CONTEXLA_ARTIFACTS_ENDPOINT"),
      artifacts_bucket: System.get_env("CONTEXLA_ARTIFACTS_BUCKET"),
      artifacts_region: System.get_env("CONTEXLA_ARTIFACTS_REGION") || "us-east-1",
      artifacts_access_key_id: System.get_env("CONTEXLA_ARTIFACTS_ACCESS_KEY_ID"),
      artifacts_secret_access_key: System.get_env("CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY")
    }
  end
end
