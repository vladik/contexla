defmodule Contexla.Platform.Secrets.EncryptionKey do
  @moduledoc """
  Resolves and loads the platform encryption key at startup.

  Resolution order:
  1. `CONTEXLA_ENCRYPTION_KEY` env var — explicit, wins always (cloud/production)
  2. `$CONTEXLA_DATA_DIR/secret_key` file — persisted from a previous run
  3. Auto-generate — creates a new key and writes it to the file for next run

  Call `ensure_loaded!/0` once at application startup before the Repo starts.
  After that, `Application.fetch_env!(:contexla, :encryption_key)` returns the key.
  """

  alias Contexla.Platform.System.DataDir

  @key_file "secret_key"

  @doc """
  Resolves the encryption key and stores it in application env.
  Safe to call multiple times — returns immediately if already loaded.
  """
  def ensure_loaded! do
    key =
      case Application.get_env(:contexla, :encryption_key) do
        nil ->
          key = resolve()
          Application.put_env(:contexla, :encryption_key, key)
          key

        existing ->
          existing
      end

    validate_key!(key)
    key
  end

  @doc "Where the active key came from. Useful for the settings UI."
  def source do
    cond do
      System.get_env("CONTEXLA_ENCRYPTION_KEY") -> :env_var
      File.exists?(key_path()) -> {:file, key_path()}
      true -> :config
    end
  end

  @doc "Full path to the key file."
  def key_path, do: DataDir.join(@key_file)

  # ── Private ─────────────────────────────────────────────────────────────────

  defp resolve do
    cond do
      key = System.get_env("CONTEXLA_ENCRYPTION_KEY") ->
        key

      File.exists?(key_path()) ->
        key_path() |> File.read!() |> String.trim()

      true ->
        generate_and_save()
    end
  end

  defp generate_and_save do
    key = :crypto.strong_rand_bytes(32) |> Base.encode64()
    path = key_path()
    DataDir.ensure_exists!()
    File.write!(path, key)
    restrict_permissions(path)
    require Logger
    Logger.warning("EncryptionKey: generated new key and saved to #{path} — back this up")
    key
  end

  defp validate_key!(key) do
    decoded = Base.decode64!(key)

    if byte_size(decoded) != 32 do
      raise "Contexla.Platform.Secrets.EncryptionKey: key must be 32 bytes, got #{byte_size(decoded)} bytes"
    end
  end

  defp restrict_permissions(path) do
    case :os.type() do
      {:unix, _} -> File.chmod!(path, 0o600)
      _ -> :ok
    end
  end
end
