defmodule Contexla.Setup.MixProject do
  use Mix.Project

  def project do
    [
      app: :contexla_setup,
      version: "0.1.0",
      elixir: "~> 1.17",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [extra_applications: [:logger, :crypto]]
  end

  defp deps do
    [
      {:ex_aws, "~> 2.5"},
      {:ex_aws_s3, "~> 2.5"},
      {:hackney, "~> 1.20"},
      {:jason, "~> 1.4"},
      {:postgrex, "~> 0.19"}
    ]
  end
end
