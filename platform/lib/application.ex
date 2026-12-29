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

    case Supervisor.start_link(children, opts) do
      {:ok, pid} ->
        case verify_initialized() do
          :ok -> {:ok, pid}
          {:error, reason} -> {:error, reason}
        end

      err ->
        err
    end
  end

  defp verify_initialized do
    cli_mode = System.get_env("CONTEXLA_CLI") == "1"
    dev_mode = Application.get_env(:contexla, :dev_routes, false)

    if not dev_mode and not cli_mode do
      case Contexla.Platform.System.Settings.get("installation.id") do
        id when is_binary(id) and id != "" ->
          :ok

        _ ->
          require Logger

          Logger.error("""

          Contexla is not initialized. Run the configuration wizard:

              contexla config

          """)

          {:error, :not_initialized}
      end
    else
      :ok
    end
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
