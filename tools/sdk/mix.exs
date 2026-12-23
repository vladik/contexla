defmodule Contexla.Tools.Sdk.MixProject do
  use Mix.Project

  def project do
    [
      app: :contexla_tool_sdk,
      version: "0.1.0",
      elixir: "~> 1.17",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [extra_applications: [:logger]]
  end

  defp deps do
    [
      {:jason, "~> 1.4"},
      {:oban, "~> 2.24"},
      {:req, "~> 0.7"}
    ]
  end
end
