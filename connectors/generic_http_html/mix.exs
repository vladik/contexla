defmodule Contexla.Connectors.GenericHttpHtml.MixProject do
  use Mix.Project

  def project do
    [
      app: :generic_http_html,
      version: "0.1.0",
      elixir: "~> 1.17",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [
      mod: {Contexla.Connectors.GenericHttpHtml.Application, []},
      extra_applications: [:logger]
    ]
  end

  defp deps do
    [
      {:contexla_connector_sdk, path: "../sdk"},
      {:req, "~> 0.5"},
      {:jason, "~> 1.2"}
    ]
  end
end
