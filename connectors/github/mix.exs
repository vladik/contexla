defmodule Contexla.Connectors.Github.MixProject do
  use Mix.Project

  def project do
    [
      app: :contexla_connector_github,
      version: "0.1.0",
      elixir: "~> 1.17",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [
      mod: {Contexla.Connectors.Github.Application, []},
      extra_applications: [:logger]
    ]
  end

  defp deps do
    [
      {:contexla_connector_sdk, path: "../sdk"},
      {:contexla_connector_http_shared, path: "../http_shared"}
    ]
  end
end
