defmodule Contexla.Adapters.GenericHttpJson.MixProject do
  use Mix.Project

  def project do
    [
      app: :generic_http_json,
      version: "0.1.0",
      elixir: "~> 1.17",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [
      mod: {Contexla.Adapters.GenericHttpJson.Application, []},
      extra_applications: [:logger]
    ]
  end

  defp deps do
    [
      {:contexla_adapter_sdk, path: "../sdk"},
      {:req, "~> 0.5"},
      {:jason, "~> 1.2"}
    ]
  end
end
