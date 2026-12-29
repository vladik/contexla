defmodule Contexla.Platform.EnvironmentGuard do
  @moduledoc false

  use GenServer

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    if should_check?() do
      id = Contexla.Platform.System.Settings.get("environment.id")
      complete = Contexla.Platform.System.Settings.get("environment.complete")

      cond do
        not (is_binary(id) and id != "" and complete == "true") ->
          require Logger

          Logger.error("""

          Contexla is not fully initialized. Run the configuration wizard before starting:

              contexla config

          """)

          Process.sleep(200)
          System.halt(1)

        not s3_pair_ok?(id) ->
          Process.sleep(200)
          System.halt(1)

        true ->
          :ignore
      end
    else
      :ignore
    end
  end

  defp should_check? do
    not Application.get_env(:contexla, :dev_routes, false) and
      System.get_env("CONTEXLA_CLI") != "1"
  end

  defp s3_pair_ok?(db_id) do
    require Logger

    case build_s3_config() do
      nil ->
        Logger.error("""

        Contexla startup blocked: S3 configuration missing.
        CONTEXLA_ARTIFACTS_ENDPOINT, CONTEXLA_ARTIFACTS_BUCKET,
        CONTEXLA_ARTIFACTS_ACCESS_KEY_ID, and CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY
        must be set before starting the platform.
        Run: contexla config

        """)

        false

      config ->
        case Contexla.Platform.System.Environment.read_s3_id(config) do
          {:ok, ^db_id} ->
            true

          {:ok, other_id} ->
            Logger.error("""

            Contexla environment pair mismatch.
            DB environment ID:  #{db_id}
            S3 environment ID:  #{other_id}

            The database and S3 bucket belong to different environments.
            Run: contexla config

            """)

            false

          {:error, :not_found} ->
            Logger.error("""

            Contexla S3 ownership marker not found.
            Run: contexla config

            """)

            false

          {:error, reason} ->
            Logger.error(
              "EnvironmentGuard: S3 pair check failed (#{inspect(reason)}) — blocking startup"
            )

            false
        end
    end
  end

  defp build_s3_config do
    endpoint = System.get_env("CONTEXLA_ARTIFACTS_ENDPOINT")
    bucket = System.get_env("CONTEXLA_ARTIFACTS_BUCKET")
    region = System.get_env("CONTEXLA_ARTIFACTS_REGION") || "us-east-1"
    access_key_id = System.get_env("CONTEXLA_ARTIFACTS_ACCESS_KEY_ID")
    secret_access_key = System.get_env("CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY")

    if is_binary(endpoint) and endpoint != "" and
         is_binary(bucket) and bucket != "" and
         is_binary(access_key_id) and access_key_id != "" and
         is_binary(secret_access_key) and secret_access_key != "" do
      %{
        artifacts_endpoint: endpoint,
        artifacts_bucket: bucket,
        artifacts_region: region,
        artifacts_access_key_id: access_key_id,
        artifacts_secret_access_key: secret_access_key
      }
    else
      nil
    end
  end
end
