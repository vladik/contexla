defmodule Contexla.Applications.Sdk.MixProject do
  use Mix.Project

  def project do
    [
      app: :contexla_application_sdk,
      version: "0.1.0",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger]
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:jason, "~> 1.4"},
      {:oban, "~> 2.24"},
      {:ecto_sql, "~> 3.14"},
      {:postgrex, "~> 0.23"},
      {:req, "~> 0.7"},
      {:bandit, "~> 1.15", only: [:dev, :test]}
    ]
  end
end
