defmodule Contexla.Cli do
  @moduledoc "Contexla CLI entry point. Invoked via bin/contexla eval."

  def main(argv \\ []) do
    argv = Enum.drop_while(argv, &(&1 == "--"))
    exit_code = Contexla.Cli.Command.dispatch(argv)
    if exit_code != 0, do: System.halt(exit_code)
  end
end
