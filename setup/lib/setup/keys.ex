defmodule Contexla.Setup.Keys do
  @moduledoc "Security key generation for new installations."

  @doc "Generate a 64-byte random secret key base, hex-encoded."
  def generate_secret_key_base do
    :crypto.strong_rand_bytes(64) |> Base.encode16(case: :lower)
  end

  @doc "Generate a 32-byte random encryption key, base64-encoded."
  def generate_encryption_key do
    :crypto.strong_rand_bytes(32) |> Base.encode64()
  end

  @doc "Print generated keys and instructions to stdout."
  def print_new_installation_keys do
    IO.puts("\nGenerated security keys for new installation:")
    IO.puts("SECRET_KEY_BASE=#{generate_secret_key_base()}")
    IO.puts("CONTEXLA_ENCRYPTION_KEY=#{generate_encryption_key()}")
    IO.puts("\nStore these values securely. They cannot be recovered after generation.")
    IO.puts("Use the same values on every node in a distributed deployment.")
  end
end
