defmodule Contexla.Connectors.Storage.MixProject do
  use Mix.Project

  def project do
    [
      app: :contexla_connector_storage,
      version: "0.1.0",
      elixir: "~> 1.17",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [
      mod: {Contexla.Connectors.Storage.Application, []},
      extra_applications: [:logger]
    ]
  end

  defp deps do
    [
      {:contexla_connector_sdk, path: "../sdk"},
      {:ex_aws, "~> 2.5"},
      {:ex_aws_s3, "~> 2.5"},
      {:hackney, "~> 4.0"},
      {:sweet_xml, "~> 0.7"},
      {:req, "~> 0.5"},
      {:jason, "~> 1.4"}
    ]
  end
end
