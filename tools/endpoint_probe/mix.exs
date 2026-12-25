defmodule Contexla.Tools.EndpointProbe.MixProject do
  use Mix.Project

  def project do
    [
      app: :endpoint_probe,
      version: "0.1.0",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: deps()
    ]
  end

  def application do
    [extra_applications: [:logger, :ssl], mod: {Contexla.Tools.EndpointProbe.Application, []}]
  end

  defp deps do
    [
      {:contexla_tool_sdk, path: "../sdk"},
      {:finch, "~> 0.18"},
      {:req, "~> 0.5"}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test"]
  defp elixirc_paths(:dev), do: ["lib", "test"]
  defp elixirc_paths(_), do: ["lib"]
end
