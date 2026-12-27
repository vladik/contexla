defmodule Contexla.Platform.BundleRegistry.Installer do
  @moduledoc """
  Scans the packages directory at startup and installs any bundles found there.

  `.contexla-app` bundles are added to `:application_packages` config.
  `.contexla-tool` bundles are added to `:tool_packages` config.
  `.contexla-connector` bundles are added to `:connector_packages` config.

  Must start before `Contexla.Platform.BundleRegistry.Store` in the supervision tree
  so that the store reads the fully populated config lists.

  Bundles are content-addressed — the same bundle always extracts to the same
  cache slot, so re-installing on restart is cheap and idempotent.
  """

  use GenServer
  require Logger

  alias Contexla.Platform.BundleRegistry.Bundle

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    packages_path = Application.get_env(:contexla, :packages_path)
    cache_path = Application.get_env(:contexla, :packages_cache_path)

    if packages_path && cache_path && File.dir?(packages_path) do
      scan_and_install(packages_path, cache_path)
    end

    {:ok, %{}}
  end

  defp scan_and_install(packages_path, cache_path) do
    app_bundles = Path.wildcard(Path.join(packages_path, "*.contexla-app"))
    tool_bundles = Path.wildcard(Path.join(packages_path, "*.contexla-tool"))
    connector_bundles = Path.wildcard(Path.join(packages_path, "*.contexla-connector"))

    if app_bundles != [] or tool_bundles != [] or connector_bundles != [] do
      Logger.info(
        "BundleRegistry installer: found #{length(app_bundles)} app(s), " <>
          "#{length(tool_bundles)} tool(s), #{length(connector_bundles)} connector(s)"
      )
    end

    app_registrations =
      Enum.flat_map(app_bundles, &install_bundle(&1, cache_path, :application))

    tool_registrations =
      Enum.flat_map(tool_bundles, &install_bundle(&1, cache_path, :tool))

    connector_registrations =
      Enum.flat_map(connector_bundles, &install_bundle(&1, cache_path, :connector))

    if app_registrations != [] do
      existing = Application.get_env(:contexla, :application_packages, [])
      Application.put_env(:contexla, :application_packages, existing ++ app_registrations)

      Logger.info(
        "BundleRegistry installer: registered #{length(app_registrations)} application(s)"
      )
    end

    if tool_registrations != [] do
      existing = Application.get_env(:contexla, :tool_packages, [])
      Application.put_env(:contexla, :tool_packages, existing ++ tool_registrations)
      Logger.info("BundleRegistry installer: registered #{length(tool_registrations)} tool(s)")
    end

    if connector_registrations != [] do
      existing = Application.get_env(:contexla, :connector_packages, [])
      Application.put_env(:contexla, :connector_packages, existing ++ connector_registrations)

      Logger.info(
        "BundleRegistry installer: registered #{length(connector_registrations)} connector(s)"
      )
    end
  end

  defp install_bundle(bundle_path, cache_path, expected_type) do
    case Bundle.install(bundle_path, cache_path) do
      {:ok, %{type: ^expected_type, ebin: ebin, entry_module: entry_module}} ->
        [%{ebin: ebin, entry_module: entry_module}]

      {:ok, %{type: other}} ->
        Logger.warning(
          "BundleRegistry installer: #{Path.basename(bundle_path)} has type #{other}, expected #{expected_type} — skipped"
        )

        []

      {:error, reason} ->
        Logger.error(
          "BundleRegistry installer: failed to install #{Path.basename(bundle_path)}: #{inspect(reason)}"
        )

        []
    end
  end
end
