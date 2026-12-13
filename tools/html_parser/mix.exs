defmodule Contexla.Tools.HtmlParser.MixProject do
  use Mix.Project

  def project do
    [
      app: :html_parser,
      version: "0.1.0",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: deps()
    ]
  end

  def application do
    [extra_applications: [:logger], mod: {Contexla.Tools.HtmlParser.Application, []}]
  end

  defp deps do
    [
      {:contexla_tool_sdk, path: "../sdk"},
      {:oban, "~> 2.24"},
      {:jason, "~> 1.4"},
      {:finch, "~> 0.18"},
      {:req, "~> 0.7"},
      {:floki, "~> 0.37"}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test"]
  defp elixirc_paths(:dev), do: ["lib", "test"]
  defp elixirc_paths(_), do: ["lib"]
end
