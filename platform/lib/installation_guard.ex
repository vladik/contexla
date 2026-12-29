defmodule Contexla.Platform.InstallationGuard do
  @moduledoc false

  use GenServer

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    if should_check?() do
      id = Contexla.Platform.System.Settings.get("installation.id")
      complete = Contexla.Platform.System.Settings.get("installation.complete")

      if is_binary(id) and id != "" and complete == "true" do
        :ignore
      else
        require Logger

        Logger.error("""

        Contexla is not fully initialized. Run the configuration wizard before starting:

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
