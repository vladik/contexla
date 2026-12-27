defmodule Contexla.Platform.SecretsEncryptionKeyTest do
  use Contexla.Platform.Test.Support.DataCase, async: false

  alias Contexla.Platform.Secrets.EncryptionKey

  describe "ensure_loaded!/0" do
    test "rejects a key that decodes to fewer than 32 bytes" do
      original = Application.get_env(:contexla, :encryption_key)

      on_exit(fn ->
        Application.delete_env(:contexla, :encryption_key)
        System.delete_env("CONTEXLA_ENCRYPTION_KEY")
        if original, do: Application.put_env(:contexla, :encryption_key, original)
      end)

      Application.delete_env(:contexla, :encryption_key)
      System.put_env("CONTEXLA_ENCRYPTION_KEY", Base.encode64("tooshort"))

      assert_raise RuntimeError, ~r/32 bytes/, fn ->
        EncryptionKey.ensure_loaded!()
      end
    end

    test "rejects a key that decodes to more than 32 bytes" do
      original = Application.get_env(:contexla, :encryption_key)

      on_exit(fn ->
        Application.delete_env(:contexla, :encryption_key)
        System.delete_env("CONTEXLA_ENCRYPTION_KEY")
        if original, do: Application.put_env(:contexla, :encryption_key, original)
      end)

      Application.delete_env(:contexla, :encryption_key)
      System.put_env("CONTEXLA_ENCRYPTION_KEY", Base.encode64(:crypto.strong_rand_bytes(64)))

      assert_raise RuntimeError, ~r/32 bytes/, fn ->
        EncryptionKey.ensure_loaded!()
      end
    end

    test "validates an already-loaded key from Application env" do
      original = Application.get_env(:contexla, :encryption_key)

      on_exit(fn ->
        Application.delete_env(:contexla, :encryption_key)
        if original, do: Application.put_env(:contexla, :encryption_key, original)
      end)

      Application.put_env(:contexla, :encryption_key, Base.encode64("tooshort"))

      assert_raise RuntimeError, ~r/32 bytes/, fn ->
        EncryptionKey.ensure_loaded!()
      end
    end

    test "accepts a valid 32-byte key already in Application env" do
      original = Application.get_env(:contexla, :encryption_key)

      on_exit(fn ->
        Application.delete_env(:contexla, :encryption_key)
        if original, do: Application.put_env(:contexla, :encryption_key, original)
      end)

      valid_key = :crypto.strong_rand_bytes(32) |> Base.encode64()
      Application.put_env(:contexla, :encryption_key, valid_key)

      assert EncryptionKey.ensure_loaded!() == valid_key
    end
  end
end
