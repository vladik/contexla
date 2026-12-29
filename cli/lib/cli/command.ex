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
      {:invalid_args, cmd, invalid} -> invalid_args(cmd, invalid)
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
    case OptionParser.parse(rest, strict: [config: :string]) do
      {parsed, [], []} -> {:config, parsed}
      {_, _, invalid} -> {:invalid_args, "config", invalid}
    end
  end

  defp parse(["upgrade" | rest]) do
    case OptionParser.parse(rest, strict: []) do
      {[], [], []} -> {:upgrade, []}
      {_, _, invalid} -> {:invalid_args, "upgrade", invalid}
    end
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

  defp run_config(opts) do
    case Keyword.get(opts, :config) do
      nil ->
        Contexla.Cli.Wizard.run()

      path ->
        Contexla.Cli.Wizard.run_from_file(path)
    end
  end

  defp run_upgrade(_opts) do
    IO.puts("Running Contexla upgrade...")

    # Call via apply/3 to avoid a compile-time dependency on the platform module.
    # At runtime both apps are loaded in the same BEAM release.
    try do
      case apply(Contexla.Platform.Release, :migrate_all, []) do
        :ok ->
          IO.puts("Migrations complete.")
          0

        {:error, reason} ->
          IO.puts("Migration failed: #{inspect(reason)}")
          1
      end
    rescue
      e ->
        IO.puts("Upgrade error: #{Exception.message(e)}")
        1
    end
  end

  defp invalid_args(cmd, invalid) do
    flags = Enum.map_join(invalid, ", ", fn {flag, _} -> flag end)
    IO.puts("contexla #{cmd}: unknown flags: #{flags}")
    IO.puts("Run: contexla --help")
    1
  end

  defp unknown_command(cmd) do
    IO.puts("Unknown command: #{cmd}")
    IO.puts("Run: contexla --help")
    1
  end
end
