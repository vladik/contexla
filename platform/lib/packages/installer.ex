defmodule Contexla.Platform.Packages.Installer do
  @moduledoc """
  Scans the packages directory at startup and installs any archives found there.

  `.contexla-app` archives are added to `:application_packages` config.
  `.contexla-tool` archives are added to `:tool_packages` config.
  `.contexla-connector` archives are added to `:connector_packages` config.

  Must start before `Contexla.Platform.Packages.Registry` in the supervision tree
  so that the registry reads the fully populated config lists.

  Archives are content-addressed — the same archive always extracts to the same
  cache slot, so re-installing on restart is cheap and idempotent.
  """

  use GenServer
  require Logger

  alias Contexla.Platform.Packages.Archive

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    packages_path = Application.get_env(:contexla, :packages_path)
    cache_path = Application.get_env(:contexla, :packages_cache_path)

    if packages_path && File.dir?(packages_path) do
      scan_and_install(packages_path, cache_path)
    end

    {:ok, %{}}
  end

  defp scan_and_install(packages_path, cache_path) do
    app_archives = Path.wildcard(Path.join(packages_path, "*.contexla-app"))
    tool_archives = Path.wildcard(Path.join(packages_path, "*.contexla-tool"))
    connector_archives = Path.wildcard(Path.join(packages_path, "*.contexla-connector"))

    if app_archives != [] or tool_archives != [] or connector_archives != [] do
      Logger.info(
        "Packages installer: found #{length(app_archives)} app(s), " <>
          "#{length(tool_archives)} tool(s), #{length(connector_archives)} connector(s)"
      )
    end

    app_registrations =
      Enum.flat_map(app_archives, &install_archive(&1, cache_path, :application))

    tool_registrations =
      Enum.flat_map(tool_archives, &install_archive(&1, cache_path, :tool))

    connector_registrations =
      Enum.flat_map(connector_archives, &install_archive(&1, cache_path, :connector))

    if app_registrations != [] do
      existing = Application.get_env(:contexla, :application_packages, [])
      Application.put_env(:contexla, :application_packages, existing ++ app_registrations)
      Logger.info("Packages installer: registered #{length(app_registrations)} application(s)")
    end

    if tool_registrations != [] do
      existing = Application.get_env(:contexla, :tool_packages, [])
      Application.put_env(:contexla, :tool_packages, existing ++ tool_registrations)
      Logger.info("Packages installer: registered #{length(tool_registrations)} tool(s)")
    end

    if connector_registrations != [] do
      existing = Application.get_env(:contexla, :connector_packages, [])
      Application.put_env(:contexla, :connector_packages, existing ++ connector_registrations)
      Logger.info("Packages installer: registered #{length(connector_registrations)} connector(s)")
    end
  end

  defp install_archive(archive_path, cache_path, expected_type) do
    case Archive.install(archive_path, cache_path) do
      {:ok, %{type: ^expected_type, ebin: ebin, entry_module: entry_module}} ->
        [%{ebin: ebin, entry_module: entry_module}]

      {:ok, %{type: other}} ->
        Logger.warning(
          "Packages installer: #{Path.basename(archive_path)} has type #{other}, expected #{expected_type} — skipped"
        )
        []

      {:error, reason} ->
        Logger.error(
          "Packages installer: failed to install #{Path.basename(archive_path)}: #{inspect(reason)}"
        )
        []
    end
  end
end
