defmodule Contexla.Platform.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    Contexla.Platform.Connections.Events.TelemetryHandler.attach()
    Contexla.Platform.Scheduling.ObanTelemetryHandler.attach()

    children = [
      Contexla.Platform.Web.Telemetry,
      Contexla.Platform.Repo,
      {DNSCluster, query: Application.get_env(:contexla, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Contexla.PubSub},
      {Oban, Application.fetch_env!(:contexla, Oban)},
      {Finch, name: Contexla.Platform.Finch, pools: %{default: [size: 25, count: 4]}},
      Contexla.Platform.Connections.OAuth.StateStore,
      Contexla.Platform.Connections.Gateway.Guard,
      Contexla.Platform.Connections.Gateway.SessionSupervisor,
      Contexla.Platform.Connections.Gateway.Sessions,
      Contexla.Platform.Packages.Installer,
      Contexla.Platform.Packages.Registry,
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
end
