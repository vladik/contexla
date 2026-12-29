defmodule Contexla.Cli.Wizard do
  @moduledoc "Interactive terminal installation wizard and automated config validator."

  alias Contexla.Cli.{Installation, Keys, Output, PortCheck, Validate}

  # ---------------------------------------------------------------------------
  # Interactive wizard entry point
  # ---------------------------------------------------------------------------

  @doc "Run the interactive guided configuration wizard. Returns an exit code integer."
  def run do
    Output.print("\nContextla Configuration Wizard\n")
    config = collect_config()

    case validate_port(config) do
      :ok -> run_db_check(config)
      code -> code
    end
  end

  # ---------------------------------------------------------------------------
  # Automated mode entry point
  # ---------------------------------------------------------------------------

  @doc """
  Non-interactive configuration from an env file. Reads key=value pairs,
  validates all required fields, and executes the installation lifecycle.
  Returns an exit code integer.
  """
  def run_from_file(path) do
    case read_env_file(path) do
      {:error, reason} ->
        Output.error("Error reading #{path}: #{reason}")
        1

      {:ok, env_map} ->
        Enum.each(env_map, fn {k, v} -> System.put_env(k, v) end)
        config = build_config_from_map(env_map)

        with :ok <- validate_required_full(config, env_map),
             :ok <- Validate.check_postgresql(config),
             :ok <- Validate.check_s3(config) do
          db_state = Validate.check_database_state(config)
          bucket_state = Validate.check_bucket_state(config)
          run_lifecycle_automated(config, db_state, bucket_state)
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
  # Private — wizard flow
  # ---------------------------------------------------------------------------

  defp run_db_check(config) do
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

  defp handle_db_state(config) do
    case Validate.check_database_state(config) do
      :fresh ->
        Output.print("Fresh database detected.")
        validate_s3_then(config, fn -> run_new_installation(config) end)

      {:owned_contexla, id} ->
        Output.print("Existing Contexla installation (ID: #{id}).")
        mode = select_mode_for_existing(id)

        validate_s3_then(config, fn ->
          case mode do
            :reconfigure -> run_reconfigure(config, id)
            :add_node -> run_add_node(config, id)
          end
        end)

      :unowned_contexla ->
        Output.print("Partial initialization detected — resuming setup.")
        validate_s3_then(config, fn -> run_new_installation(config) end)

      :existing_other ->
        Output.error("Database contains unrecognised tables. Refusing to initialise.")
        Output.print("Use a fresh database or provide the correct DATABASE_URL.")
        1

      {:error, reason} ->
        Output.error("Database check failed: #{format_error(reason)}")
        1
    end
  end

  defp validate_s3_then(config, fun) do
    Output.step("Validating S3 connectivity...")

    case Validate.check_s3(config) do
      :ok ->
        Output.success("S3: OK")
        fun.()

      {:error, reason} ->
        Output.error("S3 validation failed: #{format_error(reason)}")
        1
    end
  end

  # ---------------------------------------------------------------------------
  # Private — installation modes
  # ---------------------------------------------------------------------------

  defp run_new_installation(config) do
    {email, password} = collect_admin_credentials()
    id = Installation.generate_id()

    with :ok <- run_migrations(config),
         :ok <- write_markers(config, id),
         :ok <- bootstrap_admin(email, password) do
      run_finish(config, :new)
    else
      {:error, reason} ->
        Output.error("Installation failed: #{format_error(reason)}")
        1
    end
  end

  defp run_reconfigure(config, existing_id) do
    Output.print("Reconfiguring installation #{existing_id}...")

    result =
      case Validate.check_bucket_state(config) do
        :fresh ->
          case Installation.write_s3_marker(config, existing_id) do
            :ok ->
              Output.success("Ownership marker written to new S3 location.")
              :ok

            {:error, reason} ->
              Output.error("S3 marker write failed: #{format_error(reason)}")
              {:error, reason}
          end

        :claimed ->
          case Installation.verify_pair(config) do
            :ok ->
              Output.success("S3 ownership verified.")
              :ok

            {:error, :mismatch} ->
              Output.error("S3 marker belongs to a different installation. Aborting.")
              {:error, :mismatch}

            {:error, reason} ->
              Output.error("S3 verification failed: #{format_error(reason)}")
              {:error, reason}
          end

        :nonempty ->
          Output.print("Bucket has content but no marker. Writing marker...")

          case Installation.write_s3_marker(config, existing_id) do
            :ok ->
              Output.success("Ownership marker written.")
              :ok

            {:error, reason} ->
              Output.error("S3 marker write failed: #{format_error(reason)}")
              {:error, reason}
          end

        {:error, reason} ->
          Output.error("Bucket check failed: #{format_error(reason)}")
          {:error, reason}
      end

    case result do
      :ok -> run_finish(config, :reconfigure)
      {:error, _} -> 1
    end
  end

  defp run_add_node(config, existing_id) do
    Output.print("Configuring additional node for installation #{existing_id}...")

    case Installation.verify_pair(config) do
      :ok ->
        Output.success("Installation pair verified.")
        run_finish(config, :add_node)

      {:error, :mismatch} ->
        Output.error("DB and S3 installation IDs do not match. Aborting.")
        1

      {:error, reason} ->
        Output.error("Pair verification failed: #{format_error(reason)}")
        1
    end
  end

  # ---------------------------------------------------------------------------
  # Private — lifecycle helpers
  # ---------------------------------------------------------------------------

  defp run_migrations(_config) do
    Output.step("Running database migrations...")

    try do
      apply(Contexla.Platform.Release, :migrate_all, [])
      Output.success("Migrations complete.")
      :ok
    rescue
      e ->
        Output.error("Migration failed: #{Exception.message(e)}")
        {:error, :migration_failed}
    end
  end

  defp write_markers(config, id) do
    Output.step("Registering installation identity...")

    with :ok <- Installation.write_db_id(config, id),
         :ok <- Installation.write_s3_marker(config, id),
         :ok <- Installation.verify_pair(config) do
      Output.success("Installation identity registered (ID: #{id}).")
      :ok
    end
  end

  defp bootstrap_admin(email, password) do
    System.put_env("CONTEXLA_ADMIN_EMAIL", email)
    System.put_env("CONTEXLA_ADMIN_PASSWORD", password)

    try do
      apply(Contexla.Platform.Release, :bootstrap_admin, [])
      Output.success("Administrator account created.")
      :ok
    rescue
      e ->
        msg = Exception.message(e)

        if String.contains?(msg, "already_bootstrapped") do
          Output.print("Administrator already exists — skipping bootstrap.")
          :ok
        else
          Output.error("Bootstrap failed: #{msg}")
          {:error, :bootstrap_failed}
        end
    after
      System.delete_env("CONTEXLA_ADMIN_EMAIL")
      System.delete_env("CONTEXLA_ADMIN_PASSWORD")
    end
  end

  defp run_finish(config, installation_type) do
    {secret_key_base, encryption_key} = collect_or_generate_keys(installation_type)

    case write_config_file(config, secret_key_base, encryption_key) do
      :ok ->
        Output.success("Configuration saved to #{config_path()}.")
        Output.print("Start the platform: .\\start.bat")
        0

      {:skip, path} ->
        Output.print("Existing #{path} was not overwritten.")
        0

      {:error, reason} ->
        Output.error("Failed to write configuration: #{inspect(reason)}")
        1
    end
  end

  # ---------------------------------------------------------------------------
  # Private — automated lifecycle
  # ---------------------------------------------------------------------------

  defp run_lifecycle_automated(config, :fresh, bucket_state)
       when bucket_state in [:fresh, :nonempty] do
    id = Installation.generate_id()

    with :ok <- run_migrations(config),
         :ok <- write_markers(config, id) do
      Output.success("Installation lifecycle complete.")
      0
    else
      {:error, reason} ->
        Output.error("Lifecycle failed: #{format_error(reason)}")
        1
    end
  end

  defp run_lifecycle_automated(_config, {:owned_contexla, id}, _bucket_state) do
    Output.print(
      "Existing installation (ID: #{id}) — skipping migration and marker registration."
    )

    0
  end

  defp run_lifecycle_automated(config, :unowned_contexla, bucket_state)
       when bucket_state in [:fresh, :nonempty] do
    Output.print("Resuming incomplete installation...")
    id = Installation.generate_id()

    with :ok <- write_markers(config, id) do
      Output.success("Installation markers written.")
      0
    else
      {:error, reason} ->
        Output.error("Marker write failed: #{format_error(reason)}")
        1
    end
  end

  defp run_lifecycle_automated(_config, _, :claimed) do
    Output.error("S3 bucket is already claimed by another installation.")
    1
  end

  defp run_lifecycle_automated(_config, {:error, reason}, _) do
    Output.error("Database state check failed: #{format_error(reason)}")
    1
  end

  defp run_lifecycle_automated(_config, _, {:error, reason}) do
    Output.error("Bucket state check failed: #{format_error(reason)}")
    1
  end

  # ---------------------------------------------------------------------------
  # Private — wizard steps
  # ---------------------------------------------------------------------------

  defp select_mode_for_existing(id) do
    Output.print("\nExisting installation (ID: #{id}). What would you like to do?")
    Output.print("  1. Reconfigure (update endpoint, storage, or other settings)")
    Output.print("  2. Add node (configure this machine to join the existing cluster)")
    choice = IO.gets("Select [1]: ") |> String.trim()
    if choice == "2", do: :add_node, else: :reconfigure
  end

  defp collect_config do
    Output.print("\nInfrastructure configuration:")

    %{
      database_url: prompt_secret("DATABASE_URL", "PostgreSQL URL (ecto://user:pass@host/db)"),
      artifacts_endpoint: prompt_with_env("CONTEXLA_ARTIFACTS_ENDPOINT", "S3 endpoint URL"),
      artifacts_bucket: prompt_with_env("CONTEXLA_ARTIFACTS_BUCKET", "S3 bucket name"),
      artifacts_region:
        prompt_with_env("CONTEXLA_ARTIFACTS_REGION", "S3 region [us-east-1]")
        |> then(&if(&1 == "", do: "us-east-1", else: &1)),
      artifacts_access_key_id:
        prompt_with_env("CONTEXLA_ARTIFACTS_ACCESS_KEY_ID", "Access key ID"),
      artifacts_secret_access_key:
        prompt_secret("CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY", "Secret access key"),
      port:
        prompt_with_env("PORT", "HTTP port [4100]")
        |> then(&if(&1 == "", do: "4100", else: &1))
    }
  end

  defp collect_admin_credentials do
    Output.print("\nAdministrator account:")
    email = prompt_with_env("CONTEXLA_ADMIN_EMAIL", "Admin email")
    password = prompt_secret("CONTEXLA_ADMIN_PASSWORD", "Admin password")
    {email, password}
  end

  defp collect_or_generate_keys(:new) do
    Output.step("Generating security keys...")
    skb = Keys.generate_secret_key_base()
    enc = Keys.generate_encryption_key()
    Output.success("Security keys generated.")
    Output.print("Note: for distributed deployments, all nodes must share these keys.")
    {skb, enc}
  end

  defp collect_or_generate_keys(mode) when mode in [:add_node, :reconfigure] do
    Output.print("\nProvide the shared security keys from the existing installation:")
    skb = prompt_secret("SECRET_KEY_BASE", "SECRET_KEY_BASE")
    enc = prompt_secret("CONTEXLA_ENCRYPTION_KEY", "CONTEXLA_ENCRYPTION_KEY")
    {skb, enc}
  end

  defp validate_port(config) do
    port_str = Map.get(config, :port, "4100")

    case Integer.parse(port_str) do
      {port, ""} ->
        case PortCheck.check(port) do
          :ok ->
            Output.success("Port #{port}: available.")
            :ok

          {:error, :in_use} ->
            Output.error("Port #{port} is already in use. Choose a different port.")
            1

          {:error, reason} ->
            Output.error("Port check failed: #{inspect(reason)}")
            1
        end

      _ ->
        Output.error("Invalid port: #{port_str}")
        1
    end
  end

  # ---------------------------------------------------------------------------
  # Private — config file persistence
  # ---------------------------------------------------------------------------

  defp config_path do
    case System.get_env("CONTEXLA_CONFIG_FILE") do
      path when is_binary(path) and path != "" ->
        path

      _ ->
        case :os.type() do
          {:win32, _} ->
            programdata = System.get_env("PROGRAMDATA") || "C:\\ProgramData"
            Path.join([programdata, "Contexla", ".env.contexla"])

          _ ->
            "/etc/contexla/.env.contexla"
        end
    end
  end

  defp write_config_file(config, secret_key_base, encryption_key) do
    path = config_path()
    dir = Path.dirname(path)

    with :ok <- File.mkdir_p(dir),
         :ok <- maybe_confirm_overwrite(path) do
      do_write_config_file(path, config, secret_key_base, encryption_key)
    end
  end

  defp maybe_confirm_overwrite(path) do
    if File.exists?(path) do
      answer = IO.gets("  #{path} already exists. Overwrite? [y/N]: ") |> String.trim()
      if String.downcase(answer) == "y", do: :ok, else: {:skip, path}
    else
      :ok
    end
  end

  defp do_write_config_file(path, config, secret_key_base, encryption_key) do
    content = """
    # Contexla environment configuration
    # Generated #{DateTime.utc_now() |> DateTime.to_iso8601()}
    DATABASE_URL=#{config.database_url || ""}
    CONTEXLA_ARTIFACTS_ENDPOINT=#{config.artifacts_endpoint || ""}
    CONTEXLA_ARTIFACTS_BUCKET=#{config.artifacts_bucket || ""}
    CONTEXLA_ARTIFACTS_REGION=#{config.artifacts_region || "us-east-1"}
    CONTEXLA_ARTIFACTS_ACCESS_KEY_ID=#{config.artifacts_access_key_id || ""}
    CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY=#{config.artifacts_secret_access_key || ""}
    PORT=#{Map.get(config, :port, "4100")}
    SECRET_KEY_BASE=#{secret_key_base || ""}
    CONTEXLA_ENCRYPTION_KEY=#{encryption_key || ""}
    """

    case File.write(path, content, [:write]) do
      :ok ->
        case :os.type() do
          {:unix, _} -> File.chmod(path, 0o600)
          _ -> :ok
        end

        :ok

      {:error, reason} ->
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
      artifacts_secret_access_key: m["CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY"],
      port: m["PORT"] || "4100"
    }
  end

  defp validate_required_full(config, env_map) do
    required = [
      {:database_url, "DATABASE_URL"},
      {:artifacts_endpoint, "CONTEXLA_ARTIFACTS_ENDPOINT"},
      {:artifacts_bucket, "CONTEXLA_ARTIFACTS_BUCKET"},
      {:artifacts_access_key_id, "CONTEXLA_ARTIFACTS_ACCESS_KEY_ID"},
      {:artifacts_secret_access_key, "CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY"}
    ]

    also_required = ["SECRET_KEY_BASE", "CONTEXLA_ENCRYPTION_KEY"]

    config_missing =
      Enum.flat_map(required, fn {key, name} ->
        val = Map.get(config, key)
        if is_nil(val) or val == "", do: [name], else: []
      end)

    env_missing =
      Enum.reject(also_required, fn k ->
        v = env_map[k] || System.get_env(k)
        not is_nil(v) and v != ""
      end)

    all_missing = config_missing ++ env_missing

    if all_missing == [], do: :ok, else: {:error, :missing_required, all_missing}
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
      {:s3_write_failed, r} -> "S3 write failed — #{inspect(r)}"
      {:s3_error, r} -> "S3 error — #{inspect(r)}"
      {:bucket_creation_failed, r} -> "bucket error — #{inspect(r)}"
      :database_url_not_set -> "DATABASE_URL not set"
      :s3_config_incomplete -> "S3 configuration incomplete"
      :already_claimed -> "S3 bucket already claimed by another installation"
      :already_set -> "installation.id already set in database"
      :not_found -> "installation marker not found"
      :mismatch -> "DB and S3 installation IDs do not match"
      :migration_failed -> "database migration failed"
      :bootstrap_failed -> "admin bootstrap failed"
      other -> inspect(other)
    end
  end
end
