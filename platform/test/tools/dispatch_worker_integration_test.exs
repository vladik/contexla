defmodule Contexla.Platform.Tools.DispatchWorkerIntegrationTest do
  @moduledoc """
  Phase 2 acceptance test: Secret-backed credential resolution chain.

  Verifies the full chain:
    Secret (bearer/basic) → Browsing.IdentityProfile → BrowsingServices authorization
    → Secrets.resolve_for_use/3 → validated payload ready for DispatchWorker auth injection.

  DispatchWorker.inject_approved_credentials/3 is private; this test exercises every
  platform-layer call that worker makes, in order, confirming each step returns the
  right data shape and that the payload matches what build_browsing_auth/1 expects.
  """

  use Contexla.Platform.Test.Support.DataCase, async: true

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Platform.{Browsing, Secrets}
  alias Contexla.Platform.Browsing.Services, as: BrowsingServices

  @instance_id "00000000-0000-0001-0001-000000000001"
  @other_instance_id "00000000-0000-0001-0001-000000000002"

  defp admin_ctx, do: user_context_fixture(admin_fixture())
  defp unique_name, do: "DW Integration #{System.unique_integer([:positive])}"

  # ── Bearer token chain ───────────────────────────────────────────────────────

  describe "bearer token — full chain" do
    test "resolves bearer credentials for an authorized instance" do
      {:ok, identity} =
        Browsing.create_identity_profile(admin_ctx(), %{
          "name" => unique_name(),
          "mode" => "visitor",
          "access_mode" => "restricted",
          "authorized_instance_ids" => [@instance_id],
          "config" => %{
            "bearer_token" => "tok-ph2-bearer",
            "authorized_origins" => ["https://app.example.com:443"]
          }
        })

      # Step 1: BrowsingServices authorization gate — what DispatchWorker calls first
      # to verify the calling instance is permitted to use this identity profile.
      assert {:ok, identity_map} =
               BrowsingServices.get_identity_profile(@instance_id, identity.id)

      assert identity_map.id == identity.id

      # Step 2: Full struct load — what DispatchWorker loads to read auth_mode and
      # authorized_origins from the profile config (never from invocation input).
      assert {:ok, full_identity} = Browsing.get_identity_profile(identity.id)
      assert full_identity.config["auth_mode"] == "bearer"
      assert full_identity.config["authorized_origins"] == ["https://app.example.com:443"]

      # Step 3: Credential resolution — what DispatchWorker calls to get the secret
      # value. Only succeeds for the slot it was assigned to.
      assert {:ok, payload, _version} =
               Secrets.resolve_for_use("browsing_identity", identity.id, "authentication")

      # Payload matches the shape validate_auth_payload/1 and build_browsing_auth/1 expect.
      assert payload["auth_mode"] == "bearer"
      assert payload["token"] == "tok-ph2-bearer"
      refute Map.has_key?(payload, "password"), "raw credentials must not leak into payload"
    end

    test "unauthorized instance is rejected by BrowsingServices" do
      {:ok, identity} =
        Browsing.create_identity_profile(admin_ctx(), %{
          "name" => unique_name(),
          "mode" => "visitor",
          "access_mode" => "restricted",
          "authorized_instance_ids" => [@instance_id],
          "config" => %{
            "bearer_token" => "tok-secret",
            "authorized_origins" => ["https://app.example.com:443"]
          }
        })

      assert {:error, :unauthorized} =
               BrowsingServices.get_identity_profile(@other_instance_id, identity.id)
    end

    test "shared identity profile is accessible by any instance" do
      {:ok, identity} =
        Browsing.create_identity_profile(admin_ctx(), %{
          "name" => unique_name(),
          "mode" => "visitor",
          "access_mode" => "shared",
          "authorized_instance_ids" => [],
          "config" => %{
            "bearer_token" => "shared-tok",
            "authorized_origins" => ["https://shared.example.com:443"]
          }
        })

      assert {:ok, _} = BrowsingServices.get_identity_profile(@instance_id, identity.id)
      assert {:ok, _} = BrowsingServices.get_identity_profile(@other_instance_id, identity.id)
    end
  end

  # ── Basic auth chain ─────────────────────────────────────────────────────────

  describe "basic auth — full chain" do
    test "resolves basic auth credentials for an authorized instance" do
      {:ok, identity} =
        Browsing.create_identity_profile(admin_ctx(), %{
          "name" => unique_name(),
          "mode" => "visitor",
          "access_mode" => "restricted",
          "authorized_instance_ids" => [@instance_id],
          "config" => %{
            "basic_auth" => %{"username" => "deploy", "password" => "s3cr3t!"},
            "authorized_origins" => ["https://staging.example.com:443"]
          }
        })

      assert {:ok, _} = BrowsingServices.get_identity_profile(@instance_id, identity.id)

      assert {:ok, full_identity} = Browsing.get_identity_profile(identity.id)
      assert full_identity.config["auth_mode"] == "basic"

      assert {:ok, payload, _version} =
               Secrets.resolve_for_use("browsing_identity", identity.id, "authentication")

      assert payload["auth_mode"] == "basic"
      assert payload["username"] == "deploy"
      assert payload["password"] == "s3cr3t!"

      # Raw credentials must not persist in the profile config
      refute get_in(full_identity.config, ["basic_auth", "password"]),
             "password must not persist in profile config"
    end
  end

  # ── Anonymous profile — no secret ────────────────────────────────────────────

  describe "anonymous profile" do
    test "visitor profile without credentials has no secret assignment" do
      {:ok, identity} =
        Browsing.create_identity_profile(admin_ctx(), %{
          "name" => unique_name(),
          "mode" => "visitor",
          "access_mode" => "restricted",
          "authorized_instance_ids" => [@instance_id],
          "config" => %{}
        })

      assert {:ok, _} = BrowsingServices.get_identity_profile(@instance_id, identity.id)

      # DispatchWorker checks auth_mode and skips resolution for anonymous profiles
      assert {:ok, full_identity} = Browsing.get_identity_profile(identity.id)
      assert full_identity.config["auth_mode"] in [nil, "none"]

      # No secret assigned — resolve_for_use correctly returns :not_found
      assert {:error, :not_found} =
               Secrets.resolve_for_use("browsing_identity", identity.id, "authentication")
    end
  end

  # ── Credential rotation ──────────────────────────────────────────────────────

  describe "credential rotation" do
    test "updating bearer token creates a new secret and resolves the new value" do
      ctx = admin_ctx()

      {:ok, identity} =
        Browsing.create_identity_profile(ctx, %{
          "name" => unique_name(),
          "mode" => "visitor",
          "access_mode" => "restricted",
          "authorized_instance_ids" => [@instance_id],
          "config" => %{
            "bearer_token" => "original-tok",
            "authorized_origins" => ["https://app.example.com:443"]
          }
        })

      assert {:ok, %{"token" => "original-tok"}, _} =
               Secrets.resolve_for_use("browsing_identity", identity.id, "authentication")

      {:ok, _} =
        Browsing.update_identity_profile(ctx, identity, %{
          "config" => %{"bearer_token" => "rotated-tok"}
        })

      assert {:ok, %{"token" => "rotated-tok"}, _} =
               Secrets.resolve_for_use("browsing_identity", identity.id, "authentication")
    end

    test "partial update (name only) preserves the existing secret" do
      ctx = admin_ctx()

      {:ok, identity} =
        Browsing.create_identity_profile(ctx, %{
          "name" => unique_name(),
          "mode" => "visitor",
          "access_mode" => "restricted",
          "authorized_instance_ids" => [@instance_id],
          "config" => %{"bearer_token" => "keep-me"}
        })

      {:ok, _} =
        Browsing.update_identity_profile(ctx, identity, %{"name" => unique_name()})

      assert {:ok, %{"token" => "keep-me"}, _} =
               Secrets.resolve_for_use("browsing_identity", identity.id, "authentication")
    end
  end

  # ── auth_mode → build_browsing_auth output ───────────────────────────────────

  describe "payload shape — matches build_browsing_auth expectations" do
    # DispatchWorker's build_browsing_auth/1 pattern matches:
    #   %{"auth_mode" => "bearer", "token" => token}  → %{"auth" => %{"type" => "bearer", "token" => token}}
    #   %{"auth_mode" => "basic", "username" => u, "password" => p} → %{"auth" => %{"type" => "basic", ...}}
    # This test confirms the resolved payload satisfies those patterns.

    test "bearer payload satisfies build_browsing_auth/1 pattern" do
      {:ok, identity} =
        Browsing.create_identity_profile(admin_ctx(), %{
          "name" => unique_name(),
          "mode" => "visitor",
          "access_mode" => "shared",
          "authorized_instance_ids" => [],
          "config" => %{"bearer_token" => "build-test-tok"}
        })

      {:ok, payload, _} =
        Secrets.resolve_for_use("browsing_identity", identity.id, "authentication")

      # Simulate build_browsing_auth/1 pattern match
      assert %{"auth_mode" => "bearer", "token" => token} = payload
      assert is_binary(token) and token != ""
    end

    test "basic payload satisfies build_browsing_auth/1 pattern" do
      {:ok, identity} =
        Browsing.create_identity_profile(admin_ctx(), %{
          "name" => unique_name(),
          "mode" => "visitor",
          "access_mode" => "shared",
          "authorized_instance_ids" => [],
          "config" => %{"basic_auth" => %{"username" => "u", "password" => "p"}}
        })

      {:ok, payload, _} =
        Secrets.resolve_for_use("browsing_identity", identity.id, "authentication")

      assert %{"auth_mode" => "basic", "username" => u, "password" => p} = payload
      assert is_binary(u) and is_binary(p) and p != ""
    end
  end
end
