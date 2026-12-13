defmodule Contexla.Applications.ContentFeeder.MixProject do
  use Mix.Project

  def project do
    [
      app: :content_feeder,
      version: "0.1.0",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: deps()
    ]
  end

  def application do
    [extra_applications: [:logger], mod: {Contexla.Applications.ContentFeeder.Application, []}]
  end

  defp deps do
    [
      {:contexla_application_sdk, path: "../sdk"},
      {:contexla_ui_layout, path: "../../ui/layout"},
      {:ecto_sql, "~> 3.14"},
      {:postgrex, ">= 0.0.0"},
      {:oban, "~> 2.24"},
      {:jason, "~> 1.4"},
      {:req, "~> 0.7"},
      {:floki, "~> 0.38.0"},
      {:crontab, "~> 1.1"},
      {:bandit, "~> 1.15", only: [:dev, :test]}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test"]
  defp elixirc_paths(:dev), do: ["lib", "test"]
  defp elixirc_paths(_), do: ["lib"]
end
