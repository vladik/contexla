defmodule Contexla.Connectors.Http.Application do
  use Application

  @impl true
  def start(_type, _args) do
    Supervisor.start_link([], strategy: :one_for_one, name: Contexla.Connectors.Http.Supervisor)
  end
end
