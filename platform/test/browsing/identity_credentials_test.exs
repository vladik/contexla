defmodule Contexla.Platform.Test.Browsing.IdentityCredentialsTest do
  use Contexla.Platform.Test.Support.DataCase, async: true

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Platform.{Browsing, Secrets}
  alias Contexla.Platform.Secrets.Secret

  @instance_a "00000000-0000-0000-0000-000000000003"

  defp admin_ctx, do: user_context_fixture(admin_fixture())
  defp non_admin_ctx, do: user_context_fixture(user_fixture())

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

  describe "authorized_origins normalization" do
    test "textarea string is split into a list on save" do
      attrs =
        base_attrs(%{
          "config" => %{
            "auth_mode" => "bearer",
            "authorized_origins" => "https://example.com:443\nhttps://api.example.com:443\n"
          }
        })

      assert {:ok, identity} = Browsing.create_identity_profile(admin_ctx(), attrs)

      assert identity.config["authorized_origins"] == [
               "https://example.com:443",
               "https://api.example.com:443"
             ]
    end

    test "already-a-list values are passed through unchanged" do
      origins = ["https://staging.example.com:443"]

      attrs =
        base_attrs(%{
          "config" => %{
            "auth_mode" => "bearer",
            "authorized_origins" => origins
          }
        })

      assert {:ok, identity} = Browsing.create_identity_profile(admin_ctx(), attrs)
      assert identity.config["authorized_origins"] == origins
    end
  end

  describe "create_identity_profile/2 — Secret storage" do
    test "stores bearer token as Secret, sets auth_mode in config" do
      attrs = base_attrs(%{"config" => %{"bearer_token" => "my_token"}})

      assert {:ok, identity} = Browsing.create_identity_profile(admin_ctx(), attrs)

      refute Map.has_key?(identity.config || %{}, "bearer_token"),
             "raw bearer_token must not persist in config"

      assert identity.config["auth_mode"] == "bearer"

      assert {:ok, %{"auth_mode" => "bearer", "token" => "my_token"}, _version} =
               Secrets.resolve_for_use("browsing_identity", identity.id, "authentication")
    end

    test "stores basic auth credentials as Secret, sets auth_mode in config" do
      attrs =
        base_attrs(%{
          "config" => %{
            "basic_auth" => %{"username" => "admin", "password" => "s3cr3t"}
          }
        })

      assert {:ok, identity} = Browsing.create_identity_profile(admin_ctx(), attrs)

      refute get_in(identity.config || %{}, ["basic_auth", "password"]),
             "raw password must not persist in config"

      assert identity.config["auth_mode"] == "basic"

      assert {:ok, %{"auth_mode" => "basic", "username" => "admin", "password" => "s3cr3t"}, _} =
               Secrets.resolve_for_use("browsing_identity", identity.id, "authentication")
    end

    test "visitor profile without credentials has no Secret assignment" do
      attrs = base_attrs()

      assert {:ok, identity} = Browsing.create_identity_profile(admin_ctx(), attrs)

      assert {:error, :not_found} =
               Secrets.get_usage_for_slot("browsing_identity", identity.id, "authentication")
    end

    test "non-admin context is rejected" do
      attrs = base_attrs(%{"config" => %{"bearer_token" => "token"}})

      assert {:error, :unauthorized} =
               Browsing.create_identity_profile(non_admin_ctx(), attrs)
    end

    test "identity creation failure rolls back Secret creation" do
      bad_attrs =
        base_attrs(%{
          "name" => "",
          "config" => %{"bearer_token" => "super_secret"}
        })

      count_before = Repo.aggregate(Secret, :count)

      assert {:error, %Ecto.Changeset{}} =
               Browsing.create_identity_profile(admin_ctx(), bad_attrs)

      assert Repo.aggregate(Secret, :count) == count_before
    end
  end

  describe "update_identity_profile/3 — Secret rotation" do
    test "inline edit creates a new Secret, reusing the usage slot row" do
      ctx = admin_ctx()

      {:ok, identity} =
        Browsing.create_identity_profile(
          ctx,
          base_attrs(%{"config" => %{"bearer_token" => "original"}})
        )

      {:ok, usage_before} =
        Secrets.get_usage_for_slot("browsing_identity", identity.id, "authentication")

      {:ok, _updated} =
        Browsing.update_identity_profile(ctx, identity, %{
          "config" => %{"bearer_token" => "new_token"}
        })

      {:ok, usage_after} =
        Secrets.get_usage_for_slot("browsing_identity", identity.id, "authentication")

      # The usage slot row is reused (upsert preserves the row ID) but a NEW Secret is
      # created — the old shared Secret is never modified in place.
      assert usage_before.id == usage_after.id,
             "usage slot row must be reused (upsert)"

      assert usage_before.secret_id != usage_after.secret_id,
             "inline edit must create a new Secret, not rotate the shared one in place"

      assert {:ok, %{"token" => "new_token"}, _} =
               Secrets.resolve_for_use("browsing_identity", identity.id, "authentication")
    end

    test "partial update (name only) preserves existing Secret assignment" do
      ctx = admin_ctx()

      {:ok, identity} =
        Browsing.create_identity_profile(
          ctx,
          base_attrs(%{"config" => %{"bearer_token" => "keep_me"}})
        )

      {:ok, usage_before} =
        Secrets.get_usage_for_slot("browsing_identity", identity.id, "authentication")

      {:ok, updated} =
        Browsing.update_identity_profile(ctx, identity, %{
          "name" => unique_name("Renamed")
        })

      {:ok, usage_after} =
        Secrets.get_usage_for_slot("browsing_identity", updated.id, "authentication")

      assert usage_before.id == usage_after.id

      assert {:ok, %{"token" => "keep_me"}, _} =
               Secrets.resolve_for_use("browsing_identity", identity.id, "authentication")
    end

    test "selecting None removes the Secret assignment" do
      ctx = admin_ctx()

      {:ok, identity} =
        Browsing.create_identity_profile(
          ctx,
          base_attrs(%{"config" => %{"bearer_token" => "to_remove"}})
        )

      assert {:ok, _} =
               Secrets.get_usage_for_slot("browsing_identity", identity.id, "authentication")

      {:ok, _updated} =
        Browsing.update_identity_profile(ctx, identity, %{
          "auth_secret_id" => "none",
          "config" => %{}
        })

      assert {:error, :not_found} =
               Secrets.get_usage_for_slot("browsing_identity", identity.id, "authentication")
    end

    test "non-admin update is rejected" do
      ctx = admin_ctx()

      {:ok, identity} =
        Browsing.create_identity_profile(ctx, base_attrs())

      assert {:error, :unauthorized} =
               Browsing.update_identity_profile(non_admin_ctx(), identity, %{
                 "name" => unique_name("Hacked")
               })
    end
  end

  describe "delete_identity_profile/1" do
    test "deletes the Secret usage assignment for the profile" do
      ctx = admin_ctx()

      {:ok, identity} =
        Browsing.create_identity_profile(
          ctx,
          base_attrs(%{"config" => %{"bearer_token" => "token"}})
        )

      assert {:ok, _} =
               Secrets.get_usage_for_slot("browsing_identity", identity.id, "authentication")

      assert {:ok, _} = Browsing.delete_identity_profile(identity)

      assert {:error, :not_found} =
               Secrets.get_usage_for_slot("browsing_identity", identity.id, "authentication")
    end

    test "does not affect Secret assignments for other profiles" do
      ctx = admin_ctx()

      {:ok, identity1} =
        Browsing.create_identity_profile(
          ctx,
          base_attrs(%{"config" => %{"bearer_token" => "tok1"}})
        )

      {:ok, identity2} =
        Browsing.create_identity_profile(
          ctx,
          base_attrs(%{"config" => %{"bearer_token" => "tok2"}})
        )

      assert {:ok, _} = Browsing.delete_identity_profile(identity1)

      assert {:ok, %{"token" => "tok2"}, _} =
               Secrets.resolve_for_use("browsing_identity", identity2.id, "authentication")
    end
  end
end
