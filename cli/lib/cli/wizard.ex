defmodule Contexla.Cli.Wizard do
  @moduledoc "Interactive terminal installation wizard and automated config validator."

  alias Contexla.Cli.{Keys, Output, Validate}

  # ---------------------------------------------------------------------------
  # Interactive wizard entry point
  # ---------------------------------------------------------------------------

  @doc "Run the interactive guided configuration wizard. Returns an exit code integer."
  def run do
    Output.print("\nContextla Configuration Wizard\n")
    config = collect_config()

    Output.step("Validating PostgreSQL...")

    case Validate.check_postgresql(config) do
      {:error, reason} ->
        Output.error("PostgreSQL validation failed: #{format_error(reason)}")
        1

      :ok ->
        Output.success("PostgreSQL: OK")
        handle_db_state(config)
    end
  end

  # ---------------------------------------------------------------------------
  # Automated mode entry point
  # ---------------------------------------------------------------------------

  @doc """
  Non-interactive configuration from an env file.
  Reads key=value pairs, validates all required fields, and runs connectivity checks.
  Returns an exit code integer.
  """
  def run_from_file(path) do
    case read_env_file(path) do
      {:error, reason} ->
        Output.error("Error reading #{path}: #{reason}")
        1

      {:ok, env_map} ->
        config = build_config_from_map(env_map)

        with :ok <- validate_required(config),
             :ok <- Validate.check_postgresql(config),
             :ok <- Validate.check_s3(config) do
          Output.success("Configuration validated: #{path}")
          0
        else
          {:error, :missing_required, keys} ->
            Output.error("Missing required configuration: #{Enum.join(keys, ", ")}")
            1

          {:error, reason} ->
            Output.error("Validation failed: #{format_error(reason)}")
            1
        end
    end
  end

  # ---------------------------------------------------------------------------
  # Private — DB state routing
  # ---------------------------------------------------------------------------

  defp handle_db_state(config) do
    case Validate.check_database_state(config) do
      :fresh ->
        Output.print("Fresh database detected.")
        run_new_installation(config)

      {:owned_contexla, id} ->
        Output.print("Existing Contexla installation (ID: #{id}).")
        installation_type = select_installation_type(:join)
        run_storage_setup(config, installation_type)

      :unowned_contexla ->
        Output.print(
          "Contexla tables found but no installation marker — resuming incomplete setup."
        )

        run_new_installation(config)

      :existing_other ->
        Output.error("Database contains unrecognised tables. Refusing to initialise.")
        Output.print("Use a fresh database or provide the correct DATABASE_URL.")
        1

      {:error, reason} ->
        Output.error("Database check failed: #{format_error(reason)}")
        1
    end
  end

  defp run_new_installation(config) do
    installation_type = select_installation_type(:new)
    run_storage_setup(config, installation_type)
  end

  # ---------------------------------------------------------------------------
  # Private — wizard steps
  # ---------------------------------------------------------------------------

  defp select_installation_type(default) do
    IO.puts("Installation type:")
    IO.puts("  1. New installation")
    IO.puts("  2. Add node to existing installation")
    default_label = if default == :join, do: "2", else: "1"
    choice = IO.gets("Select [#{default_label}]: ") |> String.trim()
    if choice == "2", do: :join, else: :new
  end

  defp collect_config do
    IO.puts("\nInfrastructure configuration:")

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
        prompt_secret("CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY", "Secret access key")
    }
  end

  defp run_storage_setup(config, installation_type) do
    bucket_choice = IO.gets("Does the S3 bucket already exist? [Y/n]: ") |> String.trim()

    if String.downcase(bucket_choice) in ["n", "no"] do
      Output.step("Provisioning S3 bucket...")

      case Validate.ensure_bucket(config) do
        :ok ->
          Output.success("Bucket provisioned.")
          validate_s3_and_finish(config, installation_type)

        {:error, reason} ->
          Output.error("Bucket provisioning failed: #{format_error(reason)}")
          Output.print("Resolve the error above and re-run setup.")
          1
      end
    else
      validate_s3_and_finish(config, installation_type)
    end
  end

  defp validate_s3_and_finish(config, installation_type) do
    Output.step("Validating S3 connectivity...")

    case Validate.check_s3(config) do
      :ok ->
        Output.success("S3: OK")
        finish(config, installation_type)

      {:error, reason} ->
        Output.error("S3 validation failed: #{format_error(reason)}")
        Output.print("Check endpoint, bucket name, and credentials, then re-run setup.")
        1
    end
  end

  defp finish(config, installation_type) do
    {secret_key_base, encryption_key} =
      case installation_type do
        :new ->
          Output.step("Generating security keys for new installation...")
          skb = Keys.generate_secret_key_base()
          enc = Keys.generate_encryption_key()
          Output.success("SECRET_KEY_BASE and CONTEXLA_ENCRYPTION_KEY generated.")
          IO.puts("NOTE: For distributed deployments, all nodes must share the same keys.")
          {skb, enc}

        :join ->
          IO.puts("\nExisting installation: provide the shared security keys.")
          skb = prompt_secret("SECRET_KEY_BASE", "SECRET_KEY_BASE")
          enc = prompt_secret("CONTEXLA_ENCRYPTION_KEY", "CONTEXLA_ENCRYPTION_KEY")
          {skb, enc}
      end

    case write_env_file(config, secret_key_base, encryption_key) do
      :ok ->
        Output.success("Setup complete. Review .env.contexla, then start the platform.")
        0

      {:skip, path} ->
        Output.print("Setup complete. Existing #{path} was not overwritten.")
        0

      {:error, _reason} ->
        Output.print("Setup complete (config file not written — see warning above).")
        0
    end
  end

  defp write_env_file(config, secret_key_base, encryption_key) do
    path = ".env.contexla"

    if File.exists?(path) do
      overwrite = IO.gets("  .env.contexla already exists. Overwrite? [y/N]: ") |> String.trim()

      if String.downcase(overwrite) != "y" do
        {:skip, path}
      else
        do_write_env_file(path, config, secret_key_base, encryption_key)
      end
    else
      do_write_env_file(path, config, secret_key_base, encryption_key)
    end
  end

  defp do_write_env_file(path, config, secret_key_base, encryption_key) do
    content = """
    # Contexla environment configuration
    # Generated by setup wizard — review before use
    DATABASE_URL=#{config.database_url || ""}
    CONTEXLA_ARTIFACTS_ENDPOINT=#{config.artifacts_endpoint || ""}
    CONTEXLA_ARTIFACTS_BUCKET=#{config.artifacts_bucket || ""}
    CONTEXLA_ARTIFACTS_REGION=#{config.artifacts_region || "us-east-1"}
    CONTEXLA_ARTIFACTS_ACCESS_KEY_ID=#{config.artifacts_access_key_id || ""}
    CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY=#{config.artifacts_secret_access_key || ""}
    SECRET_KEY_BASE=#{secret_key_base || ""}
    # Encryption key — must be identical on all nodes sharing the same Secrets
    CONTEXLA_ENCRYPTION_KEY=#{encryption_key || ""}
    """

    case File.write(path, content, [:write]) do
      :ok ->
        case :os.type() do
          {:unix, _} -> File.chmod(path, 0o600)
          _ -> :ok
        end

        Output.success("Configuration written to #{path}")
        :ok

      {:error, reason} ->
        Output.error("Could not write config file: #{inspect(reason)}")
        {:error, reason}
    end
  end

  # ---------------------------------------------------------------------------
  # Private — automated mode helpers
  # ---------------------------------------------------------------------------

  defp read_env_file(path) do
    case File.read(path) do
      {:error, reason} ->
        {:error, :file.format_error(reason)}

      {:ok, content} ->
        env_map =
          content
          |> String.split("\n", trim: true)
          |> Enum.reject(&String.starts_with?(&1, "#"))
          |> Enum.flat_map(fn line ->
            case String.split(line, "=", parts: 2) do
              [k, v] -> [{String.trim(k), String.trim(v)}]
              _ -> []
            end
          end)
          |> Map.new()

        {:ok, env_map}
    end
  end

  defp build_config_from_map(m) do
    %{
      database_url: m["DATABASE_URL"],
      artifacts_endpoint: m["CONTEXLA_ARTIFACTS_ENDPOINT"],
      artifacts_bucket: m["CONTEXLA_ARTIFACTS_BUCKET"],
      artifacts_region: m["CONTEXLA_ARTIFACTS_REGION"] || "us-east-1",
      artifacts_access_key_id: m["CONTEXLA_ARTIFACTS_ACCESS_KEY_ID"],
      artifacts_secret_access_key: m["CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY"]
    }
  end

  defp validate_required(config) do
    required = [
      {:database_url, "DATABASE_URL"},
      {:artifacts_endpoint, "CONTEXLA_ARTIFACTS_ENDPOINT"},
      {:artifacts_bucket, "CONTEXLA_ARTIFACTS_BUCKET"},
      {:artifacts_access_key_id, "CONTEXLA_ARTIFACTS_ACCESS_KEY_ID"},
      {:artifacts_secret_access_key, "CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY"}
    ]

    missing =
      Enum.flat_map(required, fn {key, name} ->
        val = Map.get(config, key)
        if is_nil(val) or val == "", do: [name], else: []
      end)

    if missing == [], do: :ok, else: {:error, :missing_required, missing}
  end

  # ---------------------------------------------------------------------------
  # Private — IO helpers
  # ---------------------------------------------------------------------------

  defp prompt_with_env(env_key, label) do
    case System.get_env(env_key) do
      nil ->
        IO.gets("  #{label}: ") |> String.trim()

      val ->
        IO.puts("  #{label}: [from environment]")
        val
    end
  end

  defp prompt_secret(env_key, label) do
    case System.get_env(env_key) do
      nil ->
        IO.write("  #{label}: ")
        :io.get_password() |> IO.iodata_to_binary() |> String.trim()

      val ->
        IO.puts("  #{label}: [from environment]")
        val
    end
  end

  defp format_error(reason) do
    case reason do
      {:connection_failed, r} -> "connection failed — #{r}"
      {:query_failed, r} -> "query failed — #{r}"
      {:invalid_database_url, r} -> "invalid URL — #{r}"
      {:s3_probe_failed, r} -> "S3 probe failed — #{inspect(r)}"
      {:bucket_creation_failed, r} -> "bucket error — #{inspect(r)}"
      :database_url_not_set -> "DATABASE_URL not set"
      :s3_config_incomplete -> "S3 configuration incomplete"
      other -> inspect(other)
    end
  end
end
