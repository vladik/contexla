defmodule Contexla.Cli.Keys do
  @moduledoc "Security key generation for new installations."

  @doc "Generate a 64-byte random secret key base, hex-encoded (128 characters)."
  def generate_secret_key_base do
    :crypto.strong_rand_bytes(64) |> Base.encode16(case: :lower)
  end

  @doc "Generate a 32-byte random encryption key, base64-encoded."
  def generate_encryption_key do
    :crypto.strong_rand_bytes(32) |> Base.encode64()
  end
end
