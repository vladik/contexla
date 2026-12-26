defmodule Contexla.Tools.WebCrawler.Application do
  use Application

  @impl true
  def start(_type, _args) do
    children = []
    opts = [strategy: :one_for_one, name: Contexla.Tools.WebCrawler.Supervisor]
    Supervisor.start_link(children, opts)
  end
end
