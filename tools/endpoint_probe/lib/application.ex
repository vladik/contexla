defmodule Contexla.Tools.EndpointProbe.Application do
  @moduledoc false
  use Application

  @impl true
  def start(_type, _args) do
    children = [
      {Finch, name: Contexla.Tools.EndpointProbe.Finch, pools: %{default: [size: 10]}}
    ]

    opts = [strategy: :one_for_one, name: Contexla.Tools.EndpointProbe.Supervisor]
    Supervisor.start_link(children, opts)
  end
end
