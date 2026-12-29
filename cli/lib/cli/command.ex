defmodule Contexla.Cli.Command do
  @version Mix.Project.config()[:version]

  @help_text """
  Contexla CLI v#{Mix.Project.config()[:version]}
  Content Integration and Automation Platform

  Usage:
    contexla config [--config <env-file>]   Configure a new or existing installation
    contexla upgrade                        Run database migrations and upgrade checks
    contexla --help                         Show this help
    contexla --version                      Show version

  Examples:
    contexla config                         Launch guided setup wizard
    contexla config --config .env.contexla  Automated configuration from env file
    contexla upgrade                        Upgrade an existing installation
  """

  @doc """
  Dispatch argv and return an exit code integer.
  Callers (e.g. `Contexla.Cli.main/1`) are responsible for passing the code to `System.halt/1`.
  """
  def dispatch(argv) do
    case parse(argv) do
      :help -> print_help()
      :version -> print_version()
      {:config, opts} -> run_config(opts)
      {:upgrade, opts} -> run_upgrade(opts)
      {:unknown, cmd} -> unknown_command(cmd)
    end
  end

  def help_text, do: @help_text
  def version_string, do: "contexla #{@version}"

  # ---------------------------------------------------------------------------
  # Private
  # ---------------------------------------------------------------------------

  defp parse([]), do: :help
  defp parse(["--help" | _]), do: :help
  defp parse(["-h" | _]), do: :help
  defp parse(["help" | _]), do: :help
  defp parse(["--version" | _]), do: :version
  defp parse(["version" | _]), do: :version

  defp parse(["config" | rest]) do
    {parsed, _, _} = OptionParser.parse(rest, strict: [config: :string])
    {:config, parsed}
  end

  defp parse(["upgrade" | rest]) do
    {parsed, _, _} = OptionParser.parse(rest, strict: [])
    {:upgrade, parsed}
  end

  defp parse([unknown | _]), do: {:unknown, unknown}

  defp print_help do
    IO.write(@help_text)
    0
  end

  defp print_version do
    IO.puts("contexla #{@version}")
    0
  end

  defp run_config(_opts) do
    IO.puts("contexla config: not yet implemented (Phase 2).")
    IO.puts("Set required environment variables and start the platform directly.")
    0
  end

  defp run_upgrade(_opts) do
    IO.puts("contexla upgrade: not yet implemented (Phase 2).")
    IO.puts("Run: bin/contexla eval \"Contexla.Release.migrate_all()\"")
    0
  end

  defp unknown_command(cmd) do
    IO.puts("Unknown command: #{cmd}")
    IO.puts("Run: contexla --help")
    1
  end
end
