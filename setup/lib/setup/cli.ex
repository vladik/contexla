defmodule Contexla.Setup.CLI do
  @moduledoc "setup CLI entry point."

  def main(args) do
    case args do
      ["wizard"] ->
        Contexla.Setup.run_wizard()

      ["validate"] ->
        case Contexla.Setup.validate() do
          {:ok, _} ->
            IO.puts("All infrastructure checks passed.")
            System.halt(0)

          {:error, errors} ->
            Enum.each(errors, fn {k, r} -> IO.puts("FAIL #{k}: #{inspect(r)}") end)
            System.halt(1)
        end

      ["provision-storage"] ->
        case Contexla.Setup.provision_storage() do
          :ok ->
            IO.puts("Storage bucket ready.")
            System.halt(0)

          {:error, r} ->
            IO.puts("Failed: #{inspect(r)}")
            System.halt(1)
        end

      ["generate-keys"] ->
        Contexla.Setup.Keys.print_new_installation_keys()

      _ ->
        IO.puts("Usage: setup [wizard|validate|provision-storage|generate-keys]")
        System.halt(1)
    end
  end
end
