defmodule Contexla.Tools.WebBrowser.Application do
  use Application

  @impl true
  def start(_type, _args) do
    children = [Contexla.Tools.WebBrowser.PlaywrightServer]

    Supervisor.start_link(children,
      strategy: :one_for_one,
      name: Contexla.Tools.WebBrowser.Supervisor
    )
  end
end
