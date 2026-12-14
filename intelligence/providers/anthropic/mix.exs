defmodule Contexla.Intelligence.Providers.Anthropic.MixProject do
  use Mix.Project

  def project do
    [
      app: :contexla_intelligence_provider_anthropic,
      version: "0.1.0",
      elixir: "~> 1.17",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [
      extra_applications: [:logger],
      mod: {Contexla.Intelligence.Providers.Anthropic.Application, []}
    ]
  end

  defp deps do
    [
      {:contexla_intelligence_provider_sdk, path: "../sdk"},
      {:req, "~> 0.7"},
      {:jason, "~> 1.4"}
    ]
  end
end
