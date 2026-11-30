defmodule Contexla.Tools.WebBrowser.MixProject do
  use Mix.Project

  def project do
    [
      app: :web_browser,
      version: "0.1.0",
      elixir: "~> 1.17",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [mod: {Contexla.Tools.WebBrowser.Application, []}, extra_applications: [:logger]]
  end

  defp deps do
    [
      {:contexla_tool_sdk, path: "../sdk"},
      {:jason, "~> 1.2"}
    ]
  end
end
