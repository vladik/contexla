defmodule Contexla.Platform.MixProject do
  use Mix.Project

  def project do
    [
      app: :contexla,
      version: "0.1.0",
      elixir: "~> 1.17",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      releases: releases(),
      aliases: aliases(),
      deps: deps(),
      compilers: [:phoenix_live_view] ++ Mix.compilers(),
      listeners: [Phoenix.CodeReloader]
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {Contexla.Platform.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  def cli do
    [
      preferred_envs: [precommit: :test]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      {:contexla_cli, path: "../cli"},
      {:contexla_website_health, path: "../applications/website_health"},
      {:endpoint_probe, path: "../tools/endpoint_probe"},
      {:web_browser, path: "../tools/web_browser"},
      {:pbkdf2_elixir, "~> 2.0"},
      {:swoosh, "~> 1.19"},
      {:contexla_intelligence_provider_anthropic, path: "../intelligence/providers/anthropic"},
      {:contexla_intelligence_provider_ollama, path: "../intelligence/providers/ollama"},
      {:contexla_intelligence_provider_sdk, path: "../intelligence/providers/sdk"},
      {:contexla_application_sdk, path: "../applications/sdk"},
      {:contexla_tool_sdk, path: "../tools/sdk"},
      {:contexla_connector_sdk, path: "../connectors/sdk"},
      {:contexla_ui_kit, path: "../ui/kit"},
      {:contexla_ui_layout, path: "../ui/layout"},
      {:phoenix, "~> 1.8.9"},
      {:phoenix_ecto, "~> 4.5"},
      {:ecto_sql, "~> 3.13"},
      {:oban, "~> 2.24"},
      {:postgrex, ">= 0.0.0"},
      {:phoenix_html, "~> 4.1"},
      {:phoenix_live_reload, "~> 1.2", only: :dev},
      {:phoenix_live_view, "~> 1.2.0"},
      {:lazy_html, ">= 0.1.0", only: :test},
      {:phoenix_live_dashboard, "~> 0.8.3"},
      {:esbuild, "~> 0.10", runtime: Mix.env() == :dev},
      {:tailwind, "~> 0.5", runtime: Mix.env() == :dev},
      {:heroicons,
       github: "tailwindlabs/heroicons",
       tag: "v2.2.0",
       sparse: "optimized",
       app: false,
       compile: false,
       depth: 1},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:gettext, "~> 1.0"},
      {:crontab, "~> 1.1"},
      {:jason, "~> 1.2"},
      {:req, "~> 0.7"},
      {:dns_cluster, "~> 0.2.0"},
      {:bandit, "~> 1.5"},
      {:ex_aws, "~> 2.5"},
      {:ex_aws_s3, "~> 2.5"},
      {:hackney, "~> 4.0"},
      {:sweet_xml, "~> 0.7"}
    ]
  end

  defp releases do
    [
      contexla: [
        include_executables_for: [:unix, :windows],
        applications: [runtime_tools: :permanent, contexla_cli: :temporary]
      ]
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: ["deps.get", "ecto.setup", "assets.setup", "assets.build"],
      "ecto.setup": ["ecto.create", "ecto.migrate", "run priv/repo/seeds.exs"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"],
      "assets.setup": ["tailwind.install --if-missing", "esbuild.install --if-missing"],
      "assets.build": ["compile", "tailwind contexla", "esbuild contexla"],
      "assets.deploy": [
        "compile",
        "tailwind contexla --minify",
        "esbuild contexla --minify",
        "phx.digest"
      ],
      precommit: ["compile --warnings-as-errors", "deps.unlock --unused", "format", "test"]
    ]
  end
end
