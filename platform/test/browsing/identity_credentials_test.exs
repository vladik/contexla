defmodule Contexla.Platform.Test.Browsing.IdentityCredentialsTest do
  use Contexla.Platform.Test.Support.DataCase, async: true

  alias Contexla.Platform.{Browsing, Credentials}
  alias Contexla.Platform.Credentials.Credential

  @instance_a "00000000-0000-0000-0000-000000000003"
  @instance_b "00000000-0000-0000-0000-000000000004"

  defp unique_name(base \\ "Test Identity"),
    do: "#{base} #{System.unique_integer([:positive])}"

  defp base_attrs(overrides \\ %{}) do
    Map.merge(
      %{
        "name" => unique_name(),
        "mode" => "visitor",
        "access_mode" => "restricted",
        "authorized_instance_ids" => [@instance_a],
        "config" => %{}
      },
      overrides
    )
  end

  describe "create_identity_profile/1 — credential storage" do
    test "stores bearer token as encrypted ref, not plaintext" do
      attrs = base_attrs(%{"config" => %{"bearer_token_ref" => "my_token"}})

      assert {:ok, identity} = Browsing.create_identity_profile(attrs)

      ref = get_in(identity.config, ["bearer_token_ref"])
      assert Credentials.ref?(ref), "expected a $secret: ref, got: #{inspect(ref)}"
      assert {:ok, "my_token"} = Credentials.resolve(ref, @instance_a)
    end

    test "stores basic auth password as encrypted ref" do
      attrs =
        base_attrs(%{
          "config" => %{
            "basic_auth" => %{"username" => "admin", "password_ref" => "s3cr3t"}
          }
        })

      assert {:ok, identity} = Browsing.create_identity_profile(attrs)

      ref = get_in(identity.config, ["basic_auth", "password_ref"])
      assert Credentials.ref?(ref)
      assert {:ok, "s3cr3t"} = Credentials.resolve(ref, @instance_a)
    end

    test "credential is inaccessible to unauthorized instance" do
      attrs =
        base_attrs(%{
          "config" => %{"bearer_token_ref" => "secret"},
          "access_mode" => "restricted",
          "authorized_instance_ids" => [@instance_a]
        })

      {:ok, identity} = Browsing.create_identity_profile(attrs)
      ref = get_in(identity.config, ["bearer_token_ref"])

      assert {:error, :unauthorized} = Credentials.resolve(ref, @instance_b)
    end

    test "shared profile credential is accessible to any instance" do
      attrs =
        base_attrs(%{
          "config" => %{"bearer_token_ref" => "public_token"},
          "access_mode" => "shared",
          "authorized_instance_ids" => []
        })

      {:ok, identity} = Browsing.create_identity_profile(attrs)
      ref = get_in(identity.config, ["bearer_token_ref"])

      assert {:ok, "public_token"} = Credentials.resolve(ref, @instance_b)
      assert {:ok, "public_token"} = Credentials.resolve(ref, nil)
    end

    test "credential carries the profile ID as resource_id" do
      attrs = base_attrs(%{"config" => %{"bearer_token_ref" => "token"}})

      {:ok, identity} = Browsing.create_identity_profile(attrs)
      ref = get_in(identity.config, ["bearer_token_ref"])
      "$secret:" <> cred_id = ref

      cred = Repo.get!(Credential, cred_id)
      assert cred.resource_id == identity.id
      assert cred.resource_type == "identity_profile"
    end

    test "accepts atom-keyed credential fields inside config (normalized to strings)" do
      # Atom keys inside the config map (not the outer attrs) must be normalized.
      # e.g. %{"config" => %{bearer_token_ref: "value"}} instead of %{bearer_token_ref: "value"}
      attrs = base_attrs(%{"config" => %{bearer_token_ref: "atom_token"}})

      assert {:ok, identity} = Browsing.create_identity_profile(attrs)

      ref = get_in(identity.config, ["bearer_token_ref"])
      assert Credentials.ref?(ref)
      assert {:ok, "atom_token"} = Credentials.resolve(ref, @instance_a)
    end

    test "does not store credentials when identity creation fails (transaction rollback)" do
      bad_attrs =
        base_attrs(%{
          "name" => "",
          "config" => %{"bearer_token_ref" => "super_secret"}
        })

      count_before = Repo.aggregate(Credential, :count)

      assert {:error, %Ecto.Changeset{}} = Browsing.create_identity_profile(bad_attrs)

      assert Repo.aggregate(Credential, :count) == count_before
    end
  end

  describe "update_identity_profile/2 — credential rotation" do
    test "rotates bearer token: old ref invalidated, new ref resolves" do
      {:ok, identity} =
        Browsing.create_identity_profile(
          base_attrs(%{"config" => %{"bearer_token_ref" => "original"}})
        )

      old_ref = get_in(identity.config, ["bearer_token_ref"])

      {:ok, updated} =
        Browsing.update_identity_profile(identity, %{
          "config" => %{"bearer_token_ref" => "rotated"}
        })

      new_ref = get_in(updated.config, ["bearer_token_ref"])

      assert new_ref != old_ref
      assert {:error, :not_found} = Credentials.resolve(old_ref, @instance_a)
      assert {:ok, "rotated"} = Credentials.resolve(new_ref, @instance_a)
    end

    test "partial update (name only) preserves existing credential refs and config keys" do
      {:ok, identity} =
        Browsing.create_identity_profile(
          base_attrs(%{
            "config" => %{
              "bearer_token_ref" => "keep_me",
              "headers" => %{"X-Env" => "staging"}
            }
          })
        )

      bearer_ref = get_in(identity.config, ["bearer_token_ref"])

      {:ok, updated} =
        Browsing.update_identity_profile(identity, %{"name" => unique_name("Renamed")})

      assert get_in(updated.config, ["bearer_token_ref"]) == bearer_ref
      assert get_in(updated.config, ["headers"]) == %{"X-Env" => "staging"}
      assert {:ok, "keep_me"} = Credentials.resolve(bearer_ref, @instance_a)
    end

    test "adding an instance propagates to credential authorization" do
      {:ok, identity} =
        Browsing.create_identity_profile(
          base_attrs(%{
            "config" => %{"bearer_token_ref" => "secret"},
            "access_mode" => "restricted",
            "authorized_instance_ids" => [@instance_a]
          })
        )

      ref = get_in(identity.config, ["bearer_token_ref"])
      assert {:error, :unauthorized} = Credentials.resolve(ref, @instance_b)

      {:ok, _updated} =
        Browsing.update_identity_profile(identity, %{
          "access_mode" => "restricted",
          "authorized_instance_ids" => [@instance_a, @instance_b]
        })

      assert {:ok, "secret"} = Credentials.resolve(ref, @instance_a)
      assert {:ok, "secret"} = Credentials.resolve(ref, @instance_b)
    end

    test "revoking the last authorized instance blocks credential resolution" do
      {:ok, identity} =
        Browsing.create_identity_profile(
          base_attrs(%{
            "config" => %{"bearer_token_ref" => "secret"},
            "access_mode" => "restricted",
            "authorized_instance_ids" => [@instance_a]
          })
        )

      ref = get_in(identity.config, ["bearer_token_ref"])

      {:ok, _} =
        Browsing.update_identity_profile(identity, %{
          "access_mode" => "restricted",
          "authorized_instance_ids" => []
        })

      assert {:error, :unauthorized} = Credentials.resolve(ref, @instance_a)
    end
  end

  describe "delete_identity_profile/1" do
    test "deletes all credentials owned by the profile" do
      {:ok, identity} =
        Browsing.create_identity_profile(
          base_attrs(%{
            "config" => %{
              "bearer_token_ref" => "token",
              "basic_auth" => %{"username" => "u", "password_ref" => "pass"}
            }
          })
        )

      bearer_ref = get_in(identity.config, ["bearer_token_ref"])
      password_ref = get_in(identity.config, ["basic_auth", "password_ref"])

      assert {:ok, _} = Browsing.delete_identity_profile(identity)

      assert {:error, :not_found} = Credentials.resolve(bearer_ref, @instance_a)
      assert {:error, :not_found} = Credentials.resolve(password_ref, @instance_a)
    end

    test "does not affect credentials owned by other profiles" do
      {:ok, identity1} =
        Browsing.create_identity_profile(
          base_attrs(%{"config" => %{"bearer_token_ref" => "tok1"}})
        )

      {:ok, identity2} =
        Browsing.create_identity_profile(
          base_attrs(%{"config" => %{"bearer_token_ref" => "tok2"}})
        )

      ref2 = get_in(identity2.config, ["bearer_token_ref"])

      assert {:ok, _} = Browsing.delete_identity_profile(identity1)

      assert {:ok, "tok2"} = Credentials.resolve(ref2, @instance_a)
    end
  end
end
