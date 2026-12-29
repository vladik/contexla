defmodule Contexla.Cli.MixProject do
  use Mix.Project

  def project do
    [
      app: :contexla_cli,
      version: "0.1.0",
      elixir: "~> 1.17",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [
      mod: {Contexla.Cli.Application, []},
      extra_applications: [:logger, :crypto]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:owl, "~> 0.12"},
      {:postgrex, ">= 0.0.0"},
      {:ex_aws, "~> 2.5"},
      {:ex_aws_s3, "~> 2.5"},
      {:hackney, "~> 4.0"},
      {:jason, "~> 1.2"}
    ]
  end
end
