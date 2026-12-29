defmodule Contexla.Cli.KeysTest do
  use ExUnit.Case, async: true

  alias Contexla.Cli.Keys

  describe "generate_secret_key_base/0" do
    test "returns a 128-character hex string" do
      key = Keys.generate_secret_key_base()
      assert is_binary(key)
      assert byte_size(key) == 128
      assert key =~ ~r/\A[0-9a-f]{128}\z/
    end

    test "generates unique values each call" do
      assert Keys.generate_secret_key_base() != Keys.generate_secret_key_base()
    end
  end

  describe "generate_encryption_key/0" do
    test "returns a valid base64-encoded string" do
      key = Keys.generate_encryption_key()
      assert is_binary(key)
      assert {:ok, decoded} = Base.decode64(key)
      assert byte_size(decoded) == 32
    end

    test "generates unique values each call" do
      assert Keys.generate_encryption_key() != Keys.generate_encryption_key()
    end
  end
end
