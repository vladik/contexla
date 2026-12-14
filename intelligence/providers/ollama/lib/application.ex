defmodule Contexla.Intelligence.Providers.Ollama.Application do
  use Application

  def start(_type, _args) do
    Supervisor.start_link([], strategy: :one_for_one, name: __MODULE__)
  end
end
