defmodule Contexla.Platform.InstallationGuard do
  @moduledoc false

  use GenServer

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    if should_check?() do
      case Contexla.Platform.System.Settings.get("installation.id") do
        id when is_binary(id) and id != "" ->
          :ignore

        _ ->
          require Logger

          Logger.error("""

          Contexla is not initialized. Run the configuration wizard before starting:

              contexla config

          """)

          Process.sleep(200)
          System.halt(1)
      end
    else
      :ignore
    end
  end

  defp should_check? do
    not Application.get_env(:contexla, :dev_routes, false) and
      System.get_env("CONTEXLA_CLI") != "1"
  end
end
