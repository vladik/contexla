defmodule Contexla.Platform.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @dev Application.compile_env(:contexla, :dev_routes, false)

  @impl true
  def start(_type, _args) do
    Contexla.Platform.Secrets.EncryptionKey.ensure_loaded!()

    if @dev do
      :logger.add_handler_filter(:default, :econnaborted, {&drop_econnaborted/2, []})
    end

    Contexla.Platform.Connections.Events.EventHandler.attach()
    Contexla.Platform.Execution.Jobs.attach()

    # Best-effort bucket provisioning at startup. Treats "already exists" and
    # "no create permission" (externally provisioned bucket) as success.
    # Connectivity is verified independently by diagnostics.
    _ = Contexla.Platform.Artifacts.Storage.ensure_bucket()

    children = [
      Contexla.Platform.Telemetry,
      Contexla.Platform.Repo,
      {DNSCluster, query: Application.get_env(:contexla, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Contexla.PubSub},
      {Oban, Application.fetch_env!(:contexla, Oban)},
      {Finch, name: Contexla.Platform.Finch, pools: %{default: [size: 25, count: 4]}},
      Contexla.Platform.Connections.OAuth.StateStore,
      Contexla.Platform.Connections.Gateway.Guard,
      Contexla.Platform.Connections.Gateway.SessionSupervisor,
      Contexla.Platform.Connections.Gateway.Sessions,
      Contexla.Platform.BundleRegistry.Installer,
      Contexla.Platform.BundleRegistry.Store,
      Contexla.Platform.Web.Endpoint
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Contexla.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    Contexla.Platform.Web.Endpoint.config_change(changed, removed)
    :ok
  end

  defp drop_econnaborted(
         %{msg: {:report, %{label: {:gen_server, :terminate}, reason: :econnaborted}}},
         _
       ),
       do: :stop

  defp drop_econnaborted(_, _), do: :ignore
end
