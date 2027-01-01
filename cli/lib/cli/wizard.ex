defmodule Contexla.Cli.Wizard do
  @moduledoc "Interactive terminal configuration wizard and automated config validator."

  alias Contexla.Cli.{Keys, Output, PortCheck, Validate}

  @bundled_apps [
    {:tool, Contexla.Tools.EndpointProbe.Package},
    {:tool, Contexla.Tools.WebBrowser.Package}
  ]

  # ---------------------------------------------------------------------------
  # Interactive wizard entry point
  # ---------------------------------------------------------------------------

  @doc "Run the interactive guided configuration wizard. Returns an exit code integer."
  def run do
    ensure_infra_started()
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
  validates all required fields, and executes the environment lifecycle.
  Returns an exit code integer.
  """
  def run_from_file(path) do
    ensure_infra_started()

    case read_env_file(path) do
      {:error, reason} ->
        Output.error("Error reading #{path}: #{reason}")
        1

      {:ok, env_map} ->
        Enum.each(env_map, fn {k, v} -> System.put_env(k, v) end)
        mode_str = env_map["CONTEXLA_CONFIG_MODE"] || System.get_env("CONTEXLA_CONFIG_MODE")

        case parse_install_mode(mode_str) do
          {:error, :missing} ->
            Output.error("CONTEXLA_CONFIG_MODE is required (new|reconfigure|add_node)")
            1

          {:error, :invalid} ->
            Output.error(
              "Invalid CONTEXLA_CONFIG_MODE=#{mode_str}. Use: new, reconfigure, add_node"
            )

            1

          {:ok, mode} ->
            config = build_config_from_map(env_map)

            case validate_required_full(config, env_map, mode) do
              {:error, :missing_required, keys} ->
                Output.error("Missing required configuration: #{Enum.join(keys, ", ")}")
                1

              :ok ->
                case validate_port(config) do
                  :ok ->
                    with :ok <- Validate.check_postgresql(config),
                         :ok <- Validate.check_s3(config) do
                      db_state = Validate.check_database_state(config)
                      bucket_state = Validate.check_bucket_state(config)
                      run_lifecycle_automated(config, mode, db_state, bucket_state)
                    else
                      {:error, reason} ->
                        Output.error("Validation failed: #{format_error(reason)}")
                        1
                    end

                  code when is_integer(code) ->
                    code
                end
            end
        end
    end
  end

  @doc "Run the upgrade flow. Verifies environment health then applies migrations. Returns an exit code integer."
  def run_upgrade do
    ensure_infra_started()
    Output.print("\nContextla Upgrade\n")
    config = build_config_from_env()

    case verify_upgrade_prerequisites(config) do
      :ok ->
        if confirm_upgrade() do
          run_upgrade_migrations(config)
        else
          Output.print("Upgrade cancelled.")
          0
        end

      {:error, reason} ->
        Output.error("Pre-upgrade check failed: #{format_error(reason)}")
        1
    end
  end

  @doc """
  Non-interactive upgrade from an env file. Loads configuration, reconfigures
  the database connection to match the file, verifies environment health, and
  runs migrations. Returns an exit code integer.
  """
  def run_upgrade_from_file(path) do
    ensure_infra_started()

    case read_env_file(path) do
      {:error, reason} ->
        Output.error("Error reading #{path}: #{reason}")
        1

      {:ok, env_map} ->
        case {env_map["CONTEXLA_BACKUP_ACKNOWLEDGED"],
              env_map["CONTEXLA_MAINTENANCE_ACKNOWLEDGED"]} do
          {"true", "true"} ->
            Enum.each(env_map, fn {k, v} -> System.put_env(k, v) end)
            config = build_config_from_env()

            case verify_upgrade_prerequisites(config) do
              :ok ->
                Output.print("Automated upgrade from #{path}")

                case reconfigure_repo!(config.database_url) do
                  :ok ->
                    run_upgrade_migrations(config)

                  {:error, reason} ->
                    Output.error("Failed to reconfigure database: #{format_error(reason)}")
                    1
                end

              {:error, reason} ->
                Output.error("Pre-upgrade check failed: #{format_error(reason)}")
                1
            end

          {"true", _} ->
            Output.error(
              "CONTEXLA_MAINTENANCE_ACKNOWLEDGED=true is required in the env file for automated upgrade."
            )

            Output.print("Add this after confirming all runtime nodes are stopped.")
            1

          _ ->
            Output.error(
              "CONTEXLA_BACKUP_ACKNOWLEDGED=true is required in the env file for automated upgrade."
            )

            Output.print("Add this after confirming a current backup exists.")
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
        {:ok, keys} = collect_or_generate_keys(:new)
        set_keys_in_env(keys)
        validate_s3_then(config, fn -> run_new_environment(config, keys) end)

      {:owned_contexla, id} ->
        Output.print("Existing Contexla environment (ID: #{id}).")
        mode = select_mode_for_existing(id)

        case collect_or_generate_keys(mode) do
          {:ok, keys} ->
            set_keys_in_env(keys)

            validate_s3_then(config, fn ->
              case mode do
                :reconfigure -> run_reconfigure(config, id, keys)
                :add_node -> run_add_node(config, id, keys)
              end
            end)

          {:error, reason} ->
            Output.error("Key validation failed: #{format_error(reason)}")
            1
        end

      :unowned_contexla ->
        Output.error("Database has Contexla schema but no environment ID.")
        Output.print("This indicates a failed or incomplete previous configuration.")

        Output.print(
          "Use a fresh database, or run 'contexla config' after resolving the incomplete state."
        )

        1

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
  # Private — environment configuration modes
  # ---------------------------------------------------------------------------

  defp run_new_environment(config, keys) do
    case Validate.check_bucket_state(config) do
      :fresh ->
        run_new_environment_proceed(config, keys)

      :claimed ->
        Output.error("S3 bucket is already claimed by another environment.")
        Output.print("Use a fresh bucket or choose the reconfigure/add-node option.")
        1

      :nonempty ->
        Output.error("S3 bucket contains data but has no ownership marker.")
        Output.print("Use a fresh bucket for a new environment.")
        1

      {:error, reason} ->
        Output.error("Bucket state check failed: #{format_error(reason)}")
        1
    end
  end

  defp run_new_environment_proceed(config, keys) do
    if confirm_new_environment(config) do
      {email, password} = collect_admin_credentials()
      id = apply(Contexla.Platform.System.Environment, :generate_id, [])
      bundled = detect_bundled_registrations()
      set_bundled_envs(bundled)

      with :ok <- maybe_reload_bundle_registry(bundled),
           :ok <- reconfigure_repo!(config.database_url) do
        init_fun = fn ->
          with :ok <- do_run_migrations(),
               :ok <- apply(Contexla.Platform.System.Environment, :verify_schema, [config]),
               :ok <- write_markers(config, id),
               :ok <- bootstrap_admin(email, password),
               :ok <- apply(Contexla.Platform.System.Environment, :mark_complete, [config]) do
            :ok
          end
        end

        case apply(Contexla.Platform.System.Environment, :with_migration_lock, [
               config,
               init_fun
             ]) do
          :ok ->
            {secret_key_base, encryption_key} = keys

            case write_config_file(config, secret_key_base, encryption_key, bundled) do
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

          {:error, :migration_lock_held} ->
            Output.error("Cannot acquire migration lock — another initialization is in progress.")
            1

          {:error, reason} ->
            Output.error("Environment initialization failed: #{format_error(reason)}")
            1
        end
      else
        {:error, reason} ->
          Output.error("Environment configuration failed: #{format_error(reason)}")
          1
      end
    else
      Output.print("Cancelled.")
      0
    end
  end

  defp confirm_new_environment(config) do
    Output.print("""

    About to:
      - Run database migrations on #{mask_url(config.database_url)}
      - Register environment ownership markers
      - Create administrator account
    """)

    answer = IO.gets("Proceed? [Y/n]: ") |> String.trim()
    String.downcase(answer) in ["", "y", "yes"]
  end

  defp mask_url(url) when is_binary(url) do
    case URI.parse(url) do
      %{host: host, port: port, path: path} when is_binary(host) ->
        port_str = if port, do: ":#{port}", else: ""
        "ecto://[credentials]@#{host}#{port_str}#{path}"

      _ ->
        "[database]"
    end
  end

  defp mask_url(_), do: "[database]"

  defp run_reconfigure(config, existing_id, keys) do
    if confirm_reconfigure_identity(existing_id) do
      result =
        case Validate.check_bucket_state(config) do
          :fresh ->
            Output.error("S3 bucket is unclaimed — cannot safely reconfigure.")

            Output.print(
              "Reconfiguration requires the existing bucket with its ownership marker."
            )

            Output.print("If the bucket was replaced, contact support before proceeding.")
            {:error, :unclaimed_bucket}

          :claimed ->
            case apply(Contexla.Platform.System.Environment, :verify_pair, [config]) do
              :ok ->
                Output.success("S3 ownership verified.")
                :ok

              {:error, :mismatch} ->
                Output.error("S3 marker belongs to a different environment. Aborting.")
                {:error, :mismatch}

              {:error, reason} ->
                Output.error("S3 verification failed: #{format_error(reason)}")
                {:error, reason}
            end

          :nonempty ->
            Output.error("S3 bucket contains data but has no ownership marker.")
            Output.print("Cannot safely reconfigure against an unrelated bucket.")
            {:error, :unrelated_bucket}

          {:error, reason} ->
            Output.error("Bucket check failed: #{format_error(reason)}")
            {:error, reason}
        end

      case result do
        :ok ->
          {secret_key_base, encryption_key} = keys

          case write_config_file(
                 config,
                 secret_key_base,
                 encryption_key,
                 detect_bundled_registrations()
               ) do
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

        {:error, _} ->
          1
      end
    else
      Output.print("Reconfiguration cancelled.")
      0
    end
  end

  defp confirm_reconfigure_identity(id) do
    Output.print("""

    You are about to reconfigure environment: #{id}
    Ensure you have a current backup of the database and S3 bucket before proceeding.
    """)

    answer = IO.gets("  Type the environment ID to confirm: ") |> String.trim()
    answer == id
  end

  defp run_add_node(config, existing_id, keys) do
    Output.print("Configuring additional node for environment #{existing_id}...")

    case apply(Contexla.Platform.System.Environment, :verify_pair, [config]) do
      :ok ->
        Output.success("Environment pair verified.")
        {secret_key_base, encryption_key} = keys

        case write_config_file(
               config,
               secret_key_base,
               encryption_key,
               detect_bundled_registrations()
             ) do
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

      {:error, :mismatch} ->
        Output.error("DB and S3 environment IDs do not match. Aborting.")
        1

      {:error, reason} ->
        Output.error("Pair verification failed: #{format_error(reason)}")
        1
    end
  end

  # ---------------------------------------------------------------------------
  # Private — lifecycle helpers
  # ---------------------------------------------------------------------------

  defp ensure_infra_started do
    # In release eval mode (start_clean.boot), no OTP apps are started.
    # Postgrex needs :db_connection (DBConnection.Watcher) and :postgrex
    # (Postgrex.SCRAM.LockedCache); ExAws needs :hackney for HTTP transport.
    Application.ensure_all_started(:db_connection)
    Application.ensure_all_started(:postgrex)
    Application.ensure_all_started(:hackney)
    :ok
  end

  defp reconfigure_repo!(database_url) do
    Application.put_env(:contexla, Contexla.Platform.Repo,
      url: database_url,
      pool_size: 2,
      timeout: 15_000
    )

    System.put_env("DATABASE_URL", database_url)

    case Process.whereis(Contexla.Supervisor) do
      nil ->
        # eval uses start_clean.boot — no OTP apps are started. Start the platform
        # in CLI maintenance mode (CONTEXLA_CLI=1) so the Repo, DBConnection.Watcher,
        # and BundleRegistry are live before migrations or any Repo call.
        case Application.ensure_all_started(:contexla) do
          {:ok, _} -> :ok
          {:error, {app, reason}} -> {:error, {:platform_startup_failed, app, reason}}
        end

      _sup ->
        with :ok <- stop_repo() do
          case Supervisor.restart_child(Contexla.Supervisor, Contexla.Platform.Repo) do
            {:ok, _} -> :ok
            {:ok, _, _} -> :ok
            {:error, :running} -> :ok
            {:error, reason} -> {:error, {:repo_start_failed, reason}}
          end
        end
    end
  end

  defp stop_repo do
    case Process.whereis(Contexla.Supervisor) do
      nil ->
        case Process.whereis(Contexla.Platform.Repo) do
          nil ->
            :ok

          pid ->
            GenServer.stop(pid, :normal, 5_000)
            :ok
        end

      _sup ->
        case Supervisor.terminate_child(Contexla.Supervisor, Contexla.Platform.Repo) do
          :ok -> :ok
          {:error, :not_found} -> :ok
          {:error, reason} -> {:error, {:repo_terminate_failed, reason}}
        end
    end
  end

  defp suspend_workers do
    case Process.whereis(Contexla.Supervisor) do
      nil ->
        :ok

      _sup ->
        case Supervisor.terminate_child(Contexla.Supervisor, Oban) do
          :ok ->
            :ok

          {:error, :not_found} ->
            :ok

          {:error, reason} ->
            require Logger
            Logger.warning("Could not terminate Oban during migration: #{inspect(reason)}")
            :ok
        end
    end
  end

  defp resume_workers do
    case Process.whereis(Contexla.Supervisor) do
      nil ->
        :ok

      _sup ->
        case Supervisor.restart_child(Contexla.Supervisor, Oban) do
          {:ok, _} ->
            :ok

          {:ok, _, _} ->
            :ok

          {:error, :running} ->
            :ok

          {:error, :not_found} ->
            :ok

          {:error, reason} ->
            require Logger
            Logger.warning("Could not restart Oban after migration: #{inspect(reason)}")
            :ok
        end
    end
  end

  defp set_keys_in_env({secret_key_base, encryption_key}) do
    System.put_env("SECRET_KEY_BASE", secret_key_base)
    System.put_env("CONTEXLA_ENCRYPTION_KEY", encryption_key)
  end

  defp do_run_migrations do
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
    Output.step("Registering environment identity...")

    with :ok <- apply(Contexla.Platform.System.Environment, :write_db_id, [config, id]),
         :ok <- apply(Contexla.Platform.System.Environment, :write_s3_marker, [config, id]),
         :ok <- apply(Contexla.Platform.System.Environment, :verify_pair, [config]) do
      Output.success("Environment identity registered (ID: #{id}).")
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

  defp build_config_from_env do
    %{
      database_url: System.get_env("DATABASE_URL"),
      artifacts_endpoint: System.get_env("CONTEXLA_ARTIFACTS_ENDPOINT"),
      artifacts_bucket: System.get_env("CONTEXLA_ARTIFACTS_BUCKET"),
      artifacts_region: System.get_env("CONTEXLA_ARTIFACTS_REGION") || "us-east-1",
      artifacts_access_key_id: System.get_env("CONTEXLA_ARTIFACTS_ACCESS_KEY_ID"),
      artifacts_secret_access_key: System.get_env("CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY"),
      port: System.get_env("PORT") || "4100",
      phx_host: System.get_env("PHX_HOST") || "localhost"
    }
  end

  defp verify_upgrade_prerequisites(%{database_url: url} = config)
       when is_binary(url) and url != "" do
    Output.step("Verifying environment health...")

    with :ok <- Validate.check_postgresql(config) do
      case apply(Contexla.Platform.System.Environment, :read_db_id, [config]) do
        {:ok, id} when is_binary(id) and id != "" ->
          Output.print("Environment ID: #{id}")

          case apply(Contexla.Platform.System.Environment, :verify_pair, [config]) do
            :ok ->
              Output.success("Environment health verified.")
              :ok

            {:error, reason} ->
              {:error, reason}
          end

        {:ok, _} ->
          {:error, :not_initialized}

        {:error, :not_found} ->
          {:error, :not_initialized}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  defp verify_upgrade_prerequisites(_config) do
    {:error, :database_url_not_set}
  end

  defp confirm_upgrade do
    Output.print("""

    Warning: This will apply database migrations to the platform.
    Ensure you have a current backup of the database and S3 bucket.
    Ensure no users are actively accessing the platform (maintenance window).
    """)

    backup = IO.gets("  Confirm you have a current backup? [y/N]: ") |> String.trim()

    if String.downcase(backup) != "y" do
      false
    else
      maint = IO.gets("  Confirm maintenance window is active? [y/N]: ") |> String.trim()
      String.downcase(maint) == "y"
    end
  end

  defp run_upgrade_migrations(config) do
    Output.step("Running upgrade migrations...")

    upgrade_fun = fn ->
      apply(Contexla.Platform.System.Settings, :set, ["environment.complete", "false"])
      suspend_workers()

      outcome =
        try do
          apply(Contexla.Platform.Release, :migrate_all, [])
          :ok
        rescue
          e ->
            Output.error("Migration failed: #{Exception.message(e)}")
            Output.print("The database may be in a partially upgraded state.")

            Output.print(
              "Do not start the platform. Resolve the failure, then run: contexla upgrade"
            )

            {:error, :migration_failed}
        end

      resume_workers()

      with :ok <- outcome,
           :ok <- apply(Contexla.Platform.System.Environment, :verify_schema, [config]) do
        apply(Contexla.Platform.System.Settings, :set, ["environment.complete", "true"])
        Output.success("Upgrade complete.")
        :ok
      else
        {:error, reason} ->
          Output.error("Post-upgrade validation failed: #{format_error(reason)}")
          Output.print("environment.complete cleared. Resolve before restarting.")
          {:error, reason}
      end
    end

    case apply(Contexla.Platform.System.Environment, :with_migration_lock, [config, upgrade_fun]) do
      :ok ->
        0

      {:error, :migration_lock_held} ->
        Output.error("Another upgrade migration is already in progress.")
        1

      {:error, _} ->
        1
    end
  end

  # ---------------------------------------------------------------------------
  # Private — automated lifecycle
  # ---------------------------------------------------------------------------

  defp run_lifecycle_automated(config, :new, :fresh, :fresh) do
    id = apply(Contexla.Platform.System.Environment, :generate_id, [])
    skb = Keys.generate_secret_key_base()
    enc = Keys.generate_encryption_key()
    keys = {skb, enc}
    set_keys_in_env(keys)
    bundled = detect_bundled_registrations()
    set_bundled_envs(bundled)

    with :ok <- maybe_reload_bundle_registry(bundled),
         :ok <- reconfigure_repo!(config.database_url) do
      init_fun = fn ->
        with :ok <- do_run_migrations(),
             :ok <- apply(Contexla.Platform.System.Environment, :verify_schema, [config]),
             :ok <- write_markers(config, id),
             :ok <- bootstrap_admin_automated(config),
             :ok <- apply(Contexla.Platform.System.Environment, :mark_complete, [config]) do
          :ok
        end
      end

      case apply(Contexla.Platform.System.Environment, :with_migration_lock, [config, init_fun]) do
        :ok ->
          write_config_automated(config, keys, bundled)

        {:error, :migration_lock_held} ->
          Output.error("Cannot acquire migration lock — another initialization is in progress.")
          1

        {:error, reason} ->
          Output.error("Lifecycle failed: #{format_error(reason)}")
          1
      end
    else
      {:error, reason} ->
        Output.error("Lifecycle failed: #{format_error(reason)}")
        1
    end
  end

  defp run_lifecycle_automated(_config, :new, :fresh, :nonempty) do
    Output.error("S3 bucket is nonempty — refusing new environment. Use a fresh bucket.")
    1
  end

  defp run_lifecycle_automated(config, mode, {:owned_contexla, _id}, _bucket_state)
       when mode in [:reconfigure, :add_node] do
    Output.print("Verifying environment pair...")

    case apply(Contexla.Platform.System.Environment, :verify_pair, [config]) do
      :ok ->
        Output.success("Environment pair verified.")
        skb = System.get_env("SECRET_KEY_BASE")
        enc = System.get_env("CONTEXLA_ENCRYPTION_KEY")

        if is_binary(skb) and skb != "" and is_binary(enc) and enc != "" do
          write_config_automated(config, {skb, enc}, detect_bundled_registrations())
        else
          Output.error("SECRET_KEY_BASE and CONTEXLA_ENCRYPTION_KEY are required for #{mode}.")

          1
        end

      {:error, :mismatch} ->
        Output.error("DB and S3 environment IDs do not match.")
        1

      {:error, reason} ->
        Output.error("Pair verification failed: #{format_error(reason)}")
        1
    end
  end

  defp run_lifecycle_automated(_config, _mode, :unowned_contexla, _bucket_state) do
    Output.error(
      "Database has Contexla schema but no environment ID — refusing automated adoption."
    )

    Output.print("Resolve the incomplete configuration state manually before retrying.")
    1
  end

  defp run_lifecycle_automated(_config, _mode, _db_state, :claimed) do
    Output.error("S3 bucket is already claimed by another environment.")
    1
  end

  defp run_lifecycle_automated(_config, _mode, {:error, reason}, _bucket_state) do
    Output.error("Database state check failed: #{format_error(reason)}")
    1
  end

  defp run_lifecycle_automated(_config, _mode, _db_state, {:error, reason}) do
    Output.error("Bucket state check failed: #{format_error(reason)}")
    1
  end

  defp run_lifecycle_automated(_config, mode, db_state, bucket_state) do
    Output.error(
      "Cannot #{mode}: database=#{inspect(db_state)}, bucket=#{inspect(bucket_state)}."
    )

    1
  end

  defp write_config_automated(config, {secret_key_base, encryption_key}, bundled) do
    path = config_path()
    dir = Path.dirname(path)

    with :ok <- File.mkdir_p(dir) do
      case do_write_config_file(path, config, secret_key_base, encryption_key, bundled) do
        :ok ->
          Output.success("Configuration written to #{path}.")
          Output.success("Environment lifecycle complete.")
          0

        {:error, reason} ->
          Output.error("Failed to write configuration: #{inspect(reason)}")
          1
      end
    else
      {:error, reason} ->
        Output.error("Failed to create config directory: #{inspect(reason)}")
        1
    end
  end

  defp bootstrap_admin_automated(config) do
    email = System.get_env("CONTEXLA_ADMIN_EMAIL") || Map.get(config, :admin_email)
    password = System.get_env("CONTEXLA_ADMIN_PASSWORD") || Map.get(config, :admin_password)

    if is_nil(email) or is_nil(password) or email == "" or password == "" do
      Output.error(
        "CONTEXLA_ADMIN_EMAIL and CONTEXLA_ADMIN_PASSWORD are required for automated new environment configuration."
      )

      {:error, :admin_credentials_missing}
    else
      bootstrap_admin(email, password)
    end
  end

  # ---------------------------------------------------------------------------
  # Private — wizard steps
  # ---------------------------------------------------------------------------

  defp select_mode_for_existing(id) do
    Output.print("\nExisting environment (ID: #{id}). What would you like to do?")

    Output.print(
      "  1. Reconfigure an existing node (update endpoint, storage, or other settings)"
    )

    Output.print("  2. Configure an additional node (join the existing cluster)")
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
        |> then(&if(&1 == "", do: "4100", else: &1)),
      node_role:
        prompt_with_env("CONTEXLA_NODE_ROLE", "Node role (all/web/worker) [all]")
        |> then(&if(&1 == "", do: "all", else: &1)),
      topology:
        prompt_with_env("CONTEXLA_TOPOLOGY", "Topology (standalone/distributed) [standalone]")
        |> then(&if(&1 == "", do: "standalone", else: &1))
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
    {:ok, {skb, enc}}
  end

  defp collect_or_generate_keys(:reconfigure) do
    Output.print("\nProvide the shared security keys from the existing environment:")
    skb = prompt_secret("SECRET_KEY_BASE", "SECRET_KEY_BASE")
    enc = prompt_secret("CONTEXLA_ENCRYPTION_KEY", "CONTEXLA_ENCRYPTION_KEY")
    {:ok, {skb, enc}}
  end

  defp collect_or_generate_keys(:add_node) do
    Output.print("\nProvide the shared security keys from the existing environment:")
    skb = prompt_secret("SECRET_KEY_BASE", "SECRET_KEY_BASE")
    enc = prompt_secret("CONTEXLA_ENCRYPTION_KEY", "CONTEXLA_ENCRYPTION_KEY")

    with :ok <- validate_secret_key_base(skb),
         :ok <- validate_encryption_key(enc) do
      {:ok, {skb, enc}}
    end
  end

  defp validate_secret_key_base(key) when is_binary(key) do
    if String.length(key) == 128 and String.match?(key, ~r/^[0-9a-f]+$/i) do
      :ok
    else
      {:error, "SECRET_KEY_BASE must be 128 hex characters"}
    end
  end

  defp validate_encryption_key(key) when is_binary(key) do
    case Base.decode64(key) do
      {:ok, decoded} when byte_size(decoded) == 32 -> :ok
      _ -> {:error, "CONTEXLA_ENCRYPTION_KEY must be a base64-encoded 32-byte key"}
    end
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
        node = System.get_env("RELEASE_NODE") || "contexla@127.0.0.1"
        node_name = node |> String.split("@") |> hd()

        case :os.type() do
          {:win32, _} ->
            programdata = System.get_env("PROGRAMDATA") || "C:\\ProgramData"
            Path.join([programdata, "Contexla", node_name, ".env.contexla"])

          _ ->
            "/etc/contexla/#{node_name}/.env.contexla"
        end
    end
  end

  defp write_config_file(config, secret_key_base, encryption_key, bundled) do
    path = config_path()
    dir = Path.dirname(path)

    with :ok <- File.mkdir_p(dir),
         :ok <- maybe_confirm_overwrite(path) do
      do_write_config_file(path, config, secret_key_base, encryption_key, bundled)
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

  defp detect_bundled_registrations do
    configured_apps =
      System.get_env("CONTEXLA_APPLICATION_PACKAGES", "")
      |> String.split(";", trim: true)
      |> Enum.map(&{:application, &1})

    bundled_tools =
      Enum.flat_map(@bundled_apps, fn {type, module} ->
        case :code.which(module) do
          :non_existing ->
            []

          beam_path ->
            ebin = beam_path |> List.to_string() |> Path.dirname()
            entry = module |> Module.split() |> Enum.join(".")
            [{type, "#{ebin}|#{entry}"}]
        end
      end)

    configured_apps ++ bundled_tools
  end

  defp set_bundled_envs([]), do: :ok

  defp set_bundled_envs(bundled) do
    parse = fn str ->
      str
      |> String.split(";", trim: true)
      |> Enum.map(fn reg ->
        case String.split(reg, "|", parts: 2) do
          [ebin, mod] -> %{ebin: Path.expand(ebin), entry_module: mod}
          _ -> %{ebin: "", entry_module: reg}
        end
      end)
    end

    app_str =
      bundled
      |> Enum.filter(&(elem(&1, 0) == :application))
      |> Enum.map_join(";", &elem(&1, 1))

    tool_str =
      bundled
      |> Enum.filter(&(elem(&1, 0) == :tool))
      |> Enum.map_join(";", &elem(&1, 1))

    if app_str != "" do
      System.put_env("CONTEXLA_APPLICATION_PACKAGES", app_str)
      Application.put_env(:contexla, :application_packages, parse.(app_str))
    end

    if tool_str != "" do
      System.put_env("CONTEXLA_TOOL_PACKAGES", tool_str)
      Application.put_env(:contexla, :tool_packages, parse.(tool_str))
    end

    :ok
  end

  defp maybe_reload_bundle_registry([]), do: :ok

  defp maybe_reload_bundle_registry(_bundled) do
    case Process.whereis(Contexla.Supervisor) do
      nil ->
        :ok

      _sup ->
        Supervisor.terminate_child(Contexla.Supervisor, Contexla.Platform.BundleRegistry.Store)

        case Supervisor.restart_child(Contexla.Supervisor, Contexla.Platform.BundleRegistry.Store) do
          {:ok, _} -> :ok
          {:ok, _, _} -> :ok
          {:error, reason} -> {:error, {:bundle_registry_restart_failed, reason}}
        end
    end
  end

  defp do_write_config_file(path, config, secret_key_base, encryption_key, bundled) do
    app_packages =
      bundled
      |> Enum.filter(&(elem(&1, 0) == :application))
      |> Enum.map_join(";", &elem(&1, 1))

    tool_packages =
      bundled
      |> Enum.filter(&(elem(&1, 0) == :tool))
      |> Enum.map_join(";", &elem(&1, 1))

    bundled_lines =
      [
        if(app_packages != "", do: "CONTEXLA_APPLICATION_PACKAGES=#{app_packages}", else: nil),
        if(tool_packages != "", do: "CONTEXLA_TOOL_PACKAGES=#{tool_packages}", else: nil)
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.join("\n")

    base_content = """
    # Contexla environment configuration
    # Generated #{DateTime.utc_now() |> DateTime.to_iso8601()}
    DATABASE_URL=#{config.database_url || ""}
    CONTEXLA_ARTIFACTS_ENDPOINT=#{config.artifacts_endpoint || ""}
    CONTEXLA_ARTIFACTS_BUCKET=#{config.artifacts_bucket || ""}
    CONTEXLA_ARTIFACTS_REGION=#{config.artifacts_region || "us-east-1"}
    CONTEXLA_ARTIFACTS_ACCESS_KEY_ID=#{config.artifacts_access_key_id || ""}
    CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY=#{config.artifacts_secret_access_key || ""}
    PORT=#{Map.get(config, :port, "4100")}
    PHX_HOST=#{Map.get(config, :phx_host, "localhost")}
    SECRET_KEY_BASE=#{secret_key_base || ""}
    CONTEXLA_ENCRYPTION_KEY=#{encryption_key || ""}
    CONTEXLA_NODE_ROLE=#{Map.get(config, :node_role, "all")}
    CONTEXLA_TOPOLOGY=#{Map.get(config, :topology, "standalone")}
    """

    content =
      if bundled_lines != "", do: base_content <> bundled_lines <> "\n", else: base_content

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
      port: m["PORT"] || "4100",
      phx_host: m["PHX_HOST"] || "localhost",
      node_role: m["CONTEXLA_NODE_ROLE"] || "all",
      topology: m["CONTEXLA_TOPOLOGY"] || "standalone"
    }
  end

  defp parse_install_mode(nil), do: {:error, :missing}
  defp parse_install_mode(""), do: {:error, :missing}
  defp parse_install_mode("new"), do: {:ok, :new}
  defp parse_install_mode("reconfigure"), do: {:ok, :reconfigure}
  defp parse_install_mode("add_node"), do: {:ok, :add_node}
  defp parse_install_mode(_), do: {:error, :invalid}

  defp validate_required_full(config, env_map, mode) do
    required = [
      {:database_url, "DATABASE_URL"},
      {:artifacts_endpoint, "CONTEXLA_ARTIFACTS_ENDPOINT"},
      {:artifacts_bucket, "CONTEXLA_ARTIFACTS_BUCKET"},
      {:artifacts_access_key_id, "CONTEXLA_ARTIFACTS_ACCESS_KEY_ID"},
      {:artifacts_secret_access_key, "CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY"}
    ]

    config_missing =
      Enum.flat_map(required, fn {key, name} ->
        val = Map.get(config, key)
        if is_nil(val) or val == "", do: [name], else: []
      end)

    mode_specific_missing =
      case mode do
        :new ->
          ["CONTEXLA_ADMIN_EMAIL", "CONTEXLA_ADMIN_PASSWORD"]
          |> Enum.reject(fn k ->
            v = env_map[k] || System.get_env(k)
            not is_nil(v) and v != ""
          end)

        _ ->
          ["SECRET_KEY_BASE", "CONTEXLA_ENCRYPTION_KEY"]
          |> Enum.reject(fn k ->
            v = env_map[k] || System.get_env(k)
            not is_nil(v) and v != ""
          end)
      end

    all_missing = config_missing ++ mode_specific_missing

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
      {:connection_failed, r} ->
        "connection failed — #{r}"

      {:query_failed, r} ->
        "query failed — #{r}"

      {:invalid_database_url, r} ->
        "invalid URL — #{r}"

      {:s3_probe_failed, r} ->
        "S3 probe failed — #{inspect(r)}"

      {:s3_write_failed, r} ->
        "S3 write failed — #{inspect(r)}"

      {:s3_error, r} ->
        "S3 error — #{inspect(r)}"

      {:bucket_creation_failed, r} ->
        "bucket error — #{inspect(r)}"

      {:repo_start_failed, r} ->
        "Repo start failed — #{inspect(r)}"

      {:platform_startup_failed, app, r} ->
        "platform startup failed (#{app}) — #{inspect(r)}"

      {:repo_terminate_failed, r} ->
        "Repo terminate failed — #{inspect(r)}"

      :database_url_not_set ->
        "DATABASE_URL not set"

      :s3_config_incomplete ->
        "S3 configuration incomplete"

      :already_claimed ->
        "S3 bucket already claimed by another environment"

      :already_set ->
        "environment.id already set in database"

      :not_found ->
        "environment marker not found"

      :mismatch ->
        "DB and S3 environment IDs do not match"

      :migration_failed ->
        "database migration failed"

      :migration_lock_held ->
        "another migration is running — wait for it to complete"

      {:lock_error, r} ->
        "migration lock error — #{r}"

      :schema_empty ->
        "schema_migrations table is empty after migration"

      :schema_migrations_missing ->
        "schema_migrations table not found after migration"

      {:missing_migrations, versions} ->
        "#{length(versions)} required migration(s) not applied: #{Enum.join(versions, ", ")}"

      :bootstrap_failed ->
        "admin bootstrap failed"

      :admin_credentials_missing ->
        "admin credentials required (CONTEXLA_ADMIN_EMAIL, CONTEXLA_ADMIN_PASSWORD)"

      {:bundle_registry_restart_failed, r} ->
        "bundle registry restart failed — #{inspect(r)}"

      :unrelated_bucket ->
        "bucket contains data not owned by this environment"

      :unclaimed_bucket ->
        "S3 bucket is unclaimed — use the existing bucket"

      :not_initialized ->
        "environment not found — run 'contexla config' first"

      reason when is_binary(reason) ->
        reason

      other ->
        inspect(other)
    end
  end
end
