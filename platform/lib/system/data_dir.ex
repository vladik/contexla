defmodule Contexla.Platform.System.DataDir do
  @moduledoc """
  Resolves and manages the platform data directory.

  All persistent local files (encryption key, certificates, uploads) live under
  this directory. Set `CONTEXLA_DATA_DIR` to override the default.

  Default: `~/.contexla`
  """

  @doc "Absolute path to the data directory. Does not create it."
  def path do
    case System.get_env("CONTEXLA_DATA_DIR") do
      nil -> Path.expand("~/.contexla")
      dir -> Path.expand(dir)
    end
  end

  @doc "Absolute path to a subdirectory or file inside the data directory."
  def join(relative), do: Path.join(path(), relative)

  @doc "Ensures the data directory exists. Creates it if missing. Returns the path."
  def ensure_exists! do
    dir = path()
    File.mkdir_p!(dir)
    dir
  end
end
