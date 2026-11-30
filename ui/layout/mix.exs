defmodule Contexla.UI.Layout.MixProject do
  use Mix.Project

  def project do
    [
      app: :contexla_ui_layout,
      version: "0.1.0",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [extra_applications: [:logger]]
  end

  defp deps do
    [
      {:contexla_ui_kit, path: "../kit"},
      {:phoenix_live_view, "~> 1.2"},
      {:phoenix_html, "~> 4.1"},
      {:jason, "~> 1.4"}
    ]
  end
end
