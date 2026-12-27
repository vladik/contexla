defmodule Contexla.Platform.SecretsTest do
  use Contexla.Platform.Test.Support.DataCase, async: true

  alias Contexla.Platform.Secrets
  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  setup do
    admin = admin_fixture()
    ctx = user_context_fixture(admin)
    %{admin: admin, ctx: ctx}
  end

  describe "create/3" do
    test "creates a secret and returns metadata only", %{ctx: ctx} do
      {:ok, meta} = Secrets.create(ctx, %{name: "stripe-api"}, %{"key" => "sk_test_abc"})
      assert meta.name == "stripe-api"
      assert meta.version == 1
      refute Map.has_key?(meta, :encrypted_value)
    end

    test "rejects duplicate names", %{ctx: ctx} do
      {:ok, _} = Secrets.create(ctx, %{name: "dup"}, %{"x" => 1})
      {:error, cs} = Secrets.create(ctx, %{name: "dup"}, %{"x" => 2})
      assert cs.errors[:name]
    end

    test "rejects non-admin", %{} do
      user = user_fixture()
      ctx = user_context_fixture(user)
      assert {:error, :unauthorized} = Secrets.create(ctx, %{name: "x"}, %{})
    end

    test "rejects non-JSON-serializable payload", %{ctx: ctx} do
      {:error, cs} = Secrets.create(ctx, %{name: "bad-payload"}, %{"fn" => {:a, :b}})
      assert cs.errors[:encrypted_value]
    end

    test "rejects missing name", %{ctx: ctx} do
      {:error, cs} = Secrets.create(ctx, %{}, %{"v" => 1})
      assert cs.errors[:name]
    end
  end

  describe "get_metadata/2 and list_metadata/1" do
    test "returns metadata without decrypting", %{ctx: ctx} do
      {:ok, _} = Secrets.create(ctx, %{name: "meta-test"}, %{"password" => "secret"})

      rows = Secrets.list_metadata(ctx)
      row = Enum.find(rows, &(&1.name == "meta-test"))
      refute is_nil(row)

      {:ok, meta} = Secrets.get_metadata(ctx, row.id)
      assert meta.name == "meta-test"
      refute Map.has_key?(meta, :encrypted_value)
    end

    test "returns :not_found for unknown id", %{ctx: ctx} do
      assert {:error, :not_found} = Secrets.get_metadata(ctx, Ecto.UUID.generate())
    end

    test "get_metadata returns :unauthorized for non-admin", %{} do
      user = user_fixture()
      ctx = user_context_fixture(user)
      assert {:error, :unauthorized} = Secrets.get_metadata(ctx, Ecto.UUID.generate())
    end
  end

  describe "replace_value/4" do
    test "increments version and returns metadata", %{ctx: ctx} do
      {:ok, meta} = Secrets.create(ctx, %{name: "rotate-me"}, %{"v" => 1})
      {:ok, updated} = Secrets.replace_value(ctx, meta.id, %{"v" => 2}, 1)
      assert updated.version == 2
      refute Map.has_key?(updated, :encrypted_value)
    end

    test "returns version_conflict when expected_version is wrong", %{ctx: ctx} do
      {:ok, meta} = Secrets.create(ctx, %{name: "conflict-test"}, %{"v" => 1})
      assert {:error, :version_conflict} = Secrets.replace_value(ctx, meta.id, %{"v" => 2}, 999)
    end

    test "returns :unauthorized for non-admin", %{} do
      user = user_fixture()
      ctx = user_context_fixture(user)
      assert {:error, :unauthorized} = Secrets.replace_value(ctx, Ecto.UUID.generate(), %{}, 1)
    end
  end

  describe "disable/2 and enable/2" do
    test "disable sets disabled_at; enable clears it", %{ctx: ctx} do
      {:ok, meta} = Secrets.create(ctx, %{name: "toggle-test"}, %{})
      :ok = Secrets.disable(ctx, meta.id)

      {:ok, row} = Secrets.get_metadata(ctx, meta.id)
      assert row.disabled_at

      :ok = Secrets.enable(ctx, meta.id)
      {:ok, row2} = Secrets.get_metadata(ctx, meta.id)
      refute row2.disabled_at
    end
  end

  describe "delete/2" do
    test "deletes a secret with no usages", %{ctx: ctx} do
      {:ok, meta} = Secrets.create(ctx, %{name: "deletable"}, %{})
      :ok = Secrets.delete(ctx, meta.id)
      assert {:error, :not_found} = Secrets.get_metadata(ctx, meta.id)
    end

    test "returns :has_usages when secret is assigned", %{ctx: ctx} do
      {:ok, meta} = Secrets.create(ctx, %{name: "in-use"}, %{})
      {:ok, _} = Secrets.assign(ctx, meta.id, "connection", "conn-1", "default")
      assert {:error, :has_usages} = Secrets.delete(ctx, meta.id)
    end
  end

  describe "assign/5 and resolve_for_use/3" do
    test "assigns a secret and resolves by resource context", %{ctx: ctx} do
      {:ok, meta} = Secrets.create(ctx, %{name: "oauth-creds"}, %{"token" => "abc123"})
      {:ok, _usage} = Secrets.assign(ctx, meta.id, "connection", "conn-99", "oauth")
      {:ok, payload, version} = Secrets.resolve_for_use("connection", "conn-99", "oauth")
      assert payload["token"] == "abc123"
      assert version == 1
    end

    test "returns :not_found for unassigned slot" do
      assert {:error, :not_found} = Secrets.resolve_for_use("connection", "no-such", "oauth")
    end

    test "returns :disabled for a disabled secret", %{ctx: ctx} do
      {:ok, meta} = Secrets.create(ctx, %{name: "disabled-secret"}, %{"x" => 1})
      {:ok, _} = Secrets.assign(ctx, meta.id, "connection", "conn-disabled", "default")
      :ok = Secrets.disable(ctx, meta.id)
      assert {:error, :disabled} = Secrets.resolve_for_use("connection", "conn-disabled", "default")
    end
  end

  describe "assign/5 upsert correctness" do
    test "reassignment returns the persisted row's id", %{ctx: ctx} do
      {:ok, meta1} = Secrets.create(ctx, %{name: "s-upsert-1"}, %{"v" => 1})
      {:ok, meta2} = Secrets.create(ctx, %{name: "s-upsert-2"}, %{"v" => 2})

      {:ok, usage1} = Secrets.assign(ctx, meta1.id, "connection", "conn-x", "cred")
      {:ok, usage2} = Secrets.assign(ctx, meta2.id, "connection", "conn-x", "cred")

      assert usage1.id == usage2.id
      assert usage2.secret_id == meta2.id
    end
  end

  describe "encryption key validation" do
    test "ensure_loaded! rejects a key that decodes to fewer than 32 bytes" do
      original = Application.get_env(:contexla, :encryption_key)
      Application.delete_env(:contexla, :encryption_key)
      System.put_env("CONTEXLA_ENCRYPTION_KEY", Base.encode64("tooshort"))

      assert_raise RuntimeError, ~r/32 bytes/, fn ->
        Contexla.Platform.Secrets.EncryptionKey.ensure_loaded!()
      end
    after
      Application.delete_env(:contexla, :encryption_key)
      System.delete_env("CONTEXLA_ENCRYPTION_KEY")
      if original, do: Application.put_env(:contexla, :encryption_key, original)
    end
  end
end
