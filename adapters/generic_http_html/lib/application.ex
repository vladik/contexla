defmodule Contexla.Adapters.GenericHttpHtml.Application do
  use Application

  @impl true
  def start(_type, _args) do
    Supervisor.start_link([], strategy: :one_for_one, name: Contexla.Adapters.GenericHttpHtml.Supervisor)
  end
end
