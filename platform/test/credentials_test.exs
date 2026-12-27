defmodule Contexla.Platform.Test.CredentialsTest do
  use Contexla.Platform.Test.Support.DataCase, async: true

  alias Contexla.Platform.Credentials
  alias Contexla.Platform.Credentials.Credential

  @instance_a "00000000-0000-0000-0000-000000000001"
  @instance_b "00000000-0000-0000-0000-000000000002"

  describe "store/5" do
    test "returns an opaque $secret: reference" do
      assert {:ok, ref} = Credentials.store("test", nil, "key", "value")
      assert String.starts_with?(ref, "$secret:")
    end

    test "ref? recognizes stored references" do
      {:ok, ref} = Credentials.store("test", nil, "key", "value")
      assert Credentials.ref?(ref)
      refute Credentials.ref?("plain_string")
      refute Credentials.ref?("")
    end
  end

  describe "resolve/2 — shared access" do
    test "resolves for any instance including nil" do
      {:ok, ref} = Credentials.store("test", nil, "key", "secret", access_mode: :shared)

      assert {:ok, "secret"} = Credentials.resolve(ref, @instance_a)
      assert {:ok, "secret"} = Credentials.resolve(ref, @instance_b)
      assert {:ok, "secret"} = Credentials.resolve(ref, nil)
    end
  end

  describe "resolve/2 — restricted access" do
    test "resolves for the authorized instance" do
      {:ok, ref} =
        Credentials.store("test", nil, "key", "secret",
          access_mode: :restricted,
          authorized_instance_ids: [@instance_a]
        )

      assert {:ok, "secret"} = Credentials.resolve(ref, @instance_a)
    end

    test "rejects an unauthorized instance" do
      {:ok, ref} =
        Credentials.store("test", nil, "key", "secret",
          access_mode: :restricted,
          authorized_instance_ids: [@instance_a]
        )

      assert {:error, :unauthorized} = Credentials.resolve(ref, @instance_b)
    end

    test "rejects nil when access is restricted" do
      {:ok, ref} =
        Credentials.store("test", nil, "key", "secret",
          access_mode: :restricted,
          authorized_instance_ids: [@instance_a]
        )

      assert {:error, :unauthorized} = Credentials.resolve(ref, nil)
    end

    test "rejects everyone when authorized list is empty (last instance revoked)" do
      {:ok, ref} =
        Credentials.store("test", nil, "key", "secret",
          access_mode: :restricted,
          authorized_instance_ids: []
        )

      assert {:error, :unauthorized} = Credentials.resolve(ref, @instance_a)
      assert {:error, :unauthorized} = Credentials.resolve(ref, nil)
    end
  end

  describe "resolve/2 — error cases" do
    test "returns :not_found for a valid but unknown UUID" do
      unknown_ref = "$secret:#{Ecto.UUID.generate()}"
      assert {:error, :not_found} = Credentials.resolve(unknown_ref, @instance_a)
    end

    test "returns :invalid_ref for a non-UUID suffix" do
      assert {:error, :invalid_ref} = Credentials.resolve("$secret:not-a-uuid", nil)
    end

    test "returns :invalid_ref for a plain string" do
      assert {:error, :invalid_ref} = Credentials.resolve("plain_string", nil)
    end

    test "returns :expired for a past-dated credential" do
      {:ok, ref} = Credentials.store("test", nil, "key", "value", access_mode: :shared)
      "$secret:" <> id = ref

      Repo.get!(Credential, id)
      |> Ecto.Changeset.change(expires_at: ~U[2020-01-01 00:00:00Z])
      |> Repo.update!()

      assert {:error, :expired} = Credentials.resolve(ref, nil)
    end
  end

  describe "replace/5" do
    test "old reference becomes :not_found after rotation" do
      resource_id = Ecto.UUID.generate()

      {:ok, old_ref} =
        Credentials.store("test", resource_id, "token", "original", access_mode: :shared)

      {:ok, new_ref} =
        Credentials.replace("test", resource_id, "token", "rotated", access_mode: :shared)

      assert {:error, :not_found} = Credentials.resolve(old_ref, nil)
      assert {:ok, "rotated"} = Credentials.resolve(new_ref, nil)
    end

    test "without resource_id skips deletion — previous ref still accessible" do
      {:ok, ref1} = Credentials.store("test", nil, "token", "first", access_mode: :shared)
      {:ok, ref2} = Credentials.replace("test", nil, "token", "second", access_mode: :shared)

      assert {:ok, "first"} = Credentials.resolve(ref1, nil)
      assert {:ok, "second"} = Credentials.resolve(ref2, nil)
    end

    test "only deletes the matching resource+key, leaves other keys untouched" do
      resource_id = Ecto.UUID.generate()

      {:ok, token_ref} =
        Credentials.store("test", resource_id, "token", "tok", access_mode: :shared)

      {:ok, _} =
        Credentials.store("test", resource_id, "other_key", "other", access_mode: :shared)

      {:ok, _new_ref} =
        Credentials.replace("test", resource_id, "token", "tok_rotated", access_mode: :shared)

      # Only the "token" key was replaced
      assert {:error, :not_found} = Credentials.resolve(token_ref, nil)

      # "other_key" credential is unaffected
      count =
        Repo.aggregate(
          from(c in Credential,
            where:
              c.resource_type == "test" and c.resource_id == ^resource_id and c.key == "other_key"
          ),
          :count
        )

      assert count == 1
    end
  end

  describe "delete_for_resource/2" do
    test "deletes all credentials owned by the resource" do
      resource_id = Ecto.UUID.generate()
      {:ok, ref1} = Credentials.store("test", resource_id, "k1", "v1", access_mode: :shared)
      {:ok, ref2} = Credentials.store("test", resource_id, "k2", "v2", access_mode: :shared)

      Credentials.delete_for_resource("test", resource_id)

      assert {:error, :not_found} = Credentials.resolve(ref1, nil)
      assert {:error, :not_found} = Credentials.resolve(ref2, nil)
    end

    test "does not affect credentials for a different resource" do
      rid1 = Ecto.UUID.generate()
      rid2 = Ecto.UUID.generate()

      {:ok, ref1} = Credentials.store("test", rid1, "k", "v1", access_mode: :shared)
      {:ok, ref2} = Credentials.store("test", rid2, "k", "v2", access_mode: :shared)

      Credentials.delete_for_resource("test", rid1)

      assert {:error, :not_found} = Credentials.resolve(ref1, nil)
      assert {:ok, "v2"} = Credentials.resolve(ref2, nil)
    end
  end

  describe "update_authorization_for_resource/4" do
    test "blocks all access when transitioning to restricted with empty list" do
      resource_id = Ecto.UUID.generate()

      {:ok, ref} =
        Credentials.store("test", resource_id, "k", "v",
          access_mode: :restricted,
          authorized_instance_ids: [@instance_a]
        )

      Credentials.update_authorization_for_resource("test", resource_id, [], :restricted)

      assert {:error, :unauthorized} = Credentials.resolve(ref, @instance_a)
    end

    test "grants access to any instance when transitioning to shared" do
      resource_id = Ecto.UUID.generate()

      {:ok, ref} =
        Credentials.store("test", resource_id, "k", "v",
          access_mode: :restricted,
          authorized_instance_ids: [@instance_a]
        )

      Credentials.update_authorization_for_resource("test", resource_id, [], :shared)

      assert {:ok, "v"} = Credentials.resolve(ref, @instance_b)
      assert {:ok, "v"} = Credentials.resolve(ref, nil)
    end

    test "extends access to a newly added instance" do
      resource_id = Ecto.UUID.generate()

      {:ok, ref} =
        Credentials.store("test", resource_id, "k", "v",
          access_mode: :restricted,
          authorized_instance_ids: [@instance_a]
        )

      Credentials.update_authorization_for_resource(
        "test",
        resource_id,
        [@instance_a, @instance_b],
        :restricted
      )

      assert {:ok, "v"} = Credentials.resolve(ref, @instance_a)
      assert {:ok, "v"} = Credentials.resolve(ref, @instance_b)
    end
  end
end
