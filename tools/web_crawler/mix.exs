defmodule Contexla.Tools.WebCrawler.MixProject do
  use Mix.Project

  def project do
    [
      app: :web_crawler,
      version: "0.1.0",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: deps()
    ]
  end

  def application do
    [extra_applications: [:logger], mod: {Contexla.Tools.WebCrawler.Application, []}]
  end

  defp deps do
    [
      {:contexla_tool_sdk, path: "../sdk"},
      {:req, "~> 0.5"},
      {:floki, "~> 0.37"},
      {:finch, "~> 0.18"}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test"]
  defp elixirc_paths(:dev), do: ["lib", "test"]
  defp elixirc_paths(_), do: ["lib"]
end
