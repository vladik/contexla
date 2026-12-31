defmodule Contexla.Platform.Release do
  @moduledoc "Release-safe installation and diagnostic commands invoked through `bin/contexla eval`."

  @app :contexla

  @spec migrate_all() :: :ok
  def migrate_all do
    load_app!()
    migrate_platform!()
    start_for_package_migrations!()

    case Contexla.Platform.BundleRegistry.Migrations.run_all() do
      :ok -> :ok
      {:error, reason} -> raise "registered package migration failed: #{error_code(reason)}"
    end
  end

  @doc """
  Runs the Phase 6 destructive schema cleanup migrations.

  These migrations drop legacy credential columns that have been superseded by
  the Secrets domain. They are separated from `migrate_all/0` to prevent
  accidental execution during ordinary startup, `mix ecto.migrate`, or CI.

  Invoke only after the backfill verification SQL in
  `docs/operations/secrets-backfill-verification.md` returns zero rows on the
  target installation.

      bin/contexla eval "Contexla.Platform.Release.cleanup_migrate()"
  """
  @spec cleanup_migrate() :: :ok
  def cleanup_migrate do
    load_app!()
    path = Path.join(:code.priv_dir(@app), "repo/cleanup_migrations")

    for repo <- Application.fetch_env!(@app, :ecto_repos) do
      case Ecto.Migrator.with_repo(repo, fn repo ->
             Ecto.Migrator.run(repo, path, :up, all: true)
           end) do
        {:ok, _versions, _apps} -> :ok
        {:error, reason} -> raise "cleanup migration failed: #{error_code(reason)}"
      end
    end

    :ok
  end

  @spec bootstrap_admin() :: :ok
  def bootstrap_admin do
    start_app!()

    attrs = %{
      email: fetch_env!("CONTEXLA_ADMIN_EMAIL"),
      password: fetch_env!("CONTEXLA_ADMIN_PASSWORD")
    }

    case Contexla.Platform.Identity.bootstrap_admin(attrs) do
      {:ok, _user} ->
        :ok

      {:error, :already_bootstrapped} ->
        raise "administrator bootstrap refused: already_bootstrapped"

      {:error, _changeset} ->
        raise "administrator bootstrap failed: invalid_credentials"
    end
  end

  @doc """
  Writes the environment identity marker to `platform_settings`.

  Used by the CLI configuration wizard and by CI smoke tests to register an
  environment ID without starting the full application. Uses
  `Ecto.Migrator.with_repo/2` so the Repo starts and stops in isolation —
  the platform supervisor is not started and the startup-protection check
  in `Application.start/2` does not run.

      bin/contexla eval "Contexla.Platform.Release.register_environment(\\"my-id\\")"
  """
  @spec register_environment(id :: String.t()) :: :ok
  def register_environment(id) when is_binary(id) and id != "" do
    load_app!()

    for repo <- Application.fetch_env!(@app, :ecto_repos) do
      case Ecto.Migrator.with_repo(repo, fn repo ->
             now = DateTime.utc_now(:second)

             repo.insert_all(
               "platform_settings",
               [%{key: "environment.id", value: id, updated_at: now}],
               on_conflict: {:replace, [:value, :updated_at]},
               conflict_target: :key
             )

             :ok
           end) do
        {:ok, :ok, _} -> :ok
        {:error, reason} -> raise "environment marker write failed: #{error_code(reason)}"
      end
    end

    IO.puts("Environment identity registered: #{id}")
    :ok
  end

  @spec diagnostics() :: :ok
  def diagnostics do
    start_app!()
    result = Contexla.Platform.System.check()
    IO.puts(Jason.encode!(json_result(result)))

    if result.status == :ok do
      :ok
    else
      raise "diagnostics failed"
    end
  end

  defp migrate_platform! do
    for repo <- Application.fetch_env!(@app, :ecto_repos) do
      case Ecto.Migrator.with_repo(repo, fn repo ->
             Ecto.Migrator.run(repo, :up, all: true)
           end) do
        {:ok, _versions, _apps} -> :ok
        {:error, reason} -> raise "platform migration failed: #{error_code(reason)}"
      end
    end

    :ok
  end

  defp start_for_package_migrations! do
    Application.put_env(@app, :start_registered_packages, false)
    # Bypass EnvironmentGuard and web endpoint — migrations run before the
    # environment identity is registered so the guard would halt the process.
    System.put_env("CONTEXLA_CLI", "1")
    start_app!()
  end

  defp start_app! do
    case Application.ensure_all_started(@app) do
      {:ok, _applications} -> :ok
      {:error, reason} -> raise "Contexla startup failed: #{error_code(reason)}"
    end
  end

  defp load_app! do
    case Application.load(@app) do
      :ok -> :ok
      {:error, {:already_loaded, @app}} -> :ok
      {:error, reason} -> raise "Contexla load failed: #{error_code(reason)}"
    end
  end

  defp fetch_env!(name) do
    case System.fetch_env(name) do
      {:ok, value} when value != "" -> value
      _missing -> raise "#{name} is required"
    end
  end

  defp error_code(reason),
    do: Contexla.Applications.Sdk.Error.code(reason, "release_command_failed")

  defp json_result(result) do
    %{
      "status" => Atom.to_string(result.status),
      "checks" =>
        Map.new(result.checks, fn {name, status} ->
          {Atom.to_string(name), Atom.to_string(status)}
        end)
    }
  end
end
