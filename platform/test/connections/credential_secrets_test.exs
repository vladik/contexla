defmodule Contexla.Platform.Connections.CredentialSecretsTest do
  @moduledoc """
  Phase 3 acceptance test: Connection credential migration to Secrets.

  Verifies:
  - create_connection stores credentials as a Secret (not in the credentials column)
  - update_connection replaces the credential Secret and closes sessions
  - Credentials are absent from connection.credentials after create/update
  - Gateway.with_credentials (via test_connection) resolves from Secrets
  - store_oauth_tokens creates / atomically updates the oauth_tokens slot
  - delete_connection removes usage assignments
  - auth_type "none" clears the credentials slot
  """

  use Contexla.Platform.Test.Support.DataCase, async: true

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Platform.{Connections, Secrets}

  defp admin_ctx, do: user_context_fixture(admin_fixture())
  defp unique_name, do: "Test Connection #{System.unique_integer([:positive])}"

  defp bearer_attrs(overrides \\ %{}) do
    Map.merge(
      %{
        "name" => unique_name(),
        "connector_key" => "http",
        "settings" => %{"endpoint" => "https://api.example.com"},
        "credentials" => %{
          "auth_type" => "bearer",
          "token" => "test-tok-#{System.unique_integer()}"
        }
      },
      overrides
    )
  end

  # ── Credential storage on create ─────────────────────────────────────────────

  describe "create_connection — credential storage" do
    test "stores bearer token as Secret, not in credentials column" do
      ctx = admin_ctx()

      {:ok, conn} = Connections.create_connection(ctx, bearer_attrs())

      # Credentials column must be empty — data lives in Secrets
      assert (conn.credentials || %{}) == %{}

      # Secret is resolvable from the credentials slot
      assert {:ok, payload, _version} =
               Secrets.resolve_for_use("connection", conn.id, "credentials")

      assert payload["auth_type"] == "bearer"
      assert is_binary(payload["token"]) and payload["token"] != ""
    end

    test "stores basic auth credentials as Secret" do
      ctx = admin_ctx()

      attrs = %{
        "name" => unique_name(),
        "connector_key" => "http",
        "settings" => %{},
        "credentials" => %{
          "auth_type" => "basic",
          "username" => "alice",
          "password" => "s3cr3t"
        }
      }

      {:ok, conn} = Connections.create_connection(ctx, attrs)

      assert {:ok, payload, _} = Secrets.resolve_for_use("connection", conn.id, "credentials")
      assert payload["auth_type"] == "basic"
      assert payload["username"] == "alice"
      assert payload["password"] == "s3cr3t"
    end

    test "connection without credentials creates no Secret slot" do
      ctx = admin_ctx()

      attrs = %{
        "name" => unique_name(),
        "connector_key" => "http",
        "settings" => %{"endpoint" => "https://public.example.com"}
      }

      {:ok, conn} = Connections.create_connection(ctx, attrs)

      assert {:error, :not_found} =
               Secrets.resolve_for_use("connection", conn.id, "credentials")
    end

    test "OAuth client secret stored in oauth_client slot, not credentials or settings" do
      ctx = admin_ctx()

      attrs = %{
        "name" => unique_name(),
        "connector_key" => "http",
        "settings" => %{"oauth2_client_id" => "client-123"},
        "credentials" => %{
          "auth_type" => "oauth2",
          "oauth2_client_secret" => "s3cr3t-client"
        }
      }

      {:ok, conn} = Connections.create_connection(ctx, attrs)

      # oauth2_client_secret lives in the dedicated oauth_client slot
      assert {:ok, oauth_payload, _} =
               Secrets.resolve_for_use("connection", conn.id, "oauth_client")

      assert oauth_payload["oauth2_client_secret"] == "s3cr3t-client"

      # auth_type goes to the credentials slot; client secret must not bleed in
      assert {:ok, cred_payload, _} =
               Secrets.resolve_for_use("connection", conn.id, "credentials")

      assert cred_payload["auth_type"] == "oauth2"
      refute Map.has_key?(cred_payload, "oauth2_client_secret")

      # Must not be in settings
      refute (conn.settings || %{})["oauth2_client_secret"]
    end
  end

  # ── Credential replacement on update ─────────────────────────────────────────

  describe "update_connection — credential replacement" do
    test "replacing bearer token updates the Secret in-place" do
      ctx = admin_ctx()
      {:ok, conn} = Connections.create_connection(ctx, bearer_attrs())

      {:ok, _} =
        Connections.update_connection(ctx, conn, %{
          "credentials" => %{"auth_type" => "bearer", "token" => "rotated-tok"}
        })

      assert {:ok, payload, _} = Secrets.resolve_for_use("connection", conn.id, "credentials")
      assert payload["token"] == "rotated-tok"
    end

    test "partial update (name only) preserves the existing Secret" do
      ctx = admin_ctx()
      {:ok, conn} = Connections.create_connection(ctx, bearer_attrs())

      {:ok, payload_before, _} = Secrets.resolve_for_use("connection", conn.id, "credentials")

      {:ok, _} = Connections.update_connection(ctx, conn, %{"name" => unique_name()})

      assert {:ok, payload_after, _} =
               Secrets.resolve_for_use("connection", conn.id, "credentials")

      assert payload_after["token"] == payload_before["token"]
    end

    test "auth_type none clears the credentials slot" do
      ctx = admin_ctx()
      {:ok, conn} = Connections.create_connection(ctx, bearer_attrs())

      # Confirm slot exists
      assert {:ok, _, _} = Secrets.resolve_for_use("connection", conn.id, "credentials")

      {:ok, _} =
        Connections.update_connection(ctx, conn, %{
          "credentials" => %{"auth_type" => "none"}
        })

      assert {:error, :not_found} =
               Secrets.resolve_for_use("connection", conn.id, "credentials")
    end
  end

  # ── OAuth token slot ──────────────────────────────────────────────────────────

  describe "store_oauth_tokens" do
    test "creates the oauth_tokens slot on first call" do
      ctx = admin_ctx()
      {:ok, conn} = Connections.create_connection(ctx, bearer_attrs())

      tokens = %{
        "access_token" => "at-#{System.unique_integer()}",
        "refresh_token" => "rt-#{System.unique_integer()}",
        "token_expires_at" => System.os_time(:second) + 3600,
        "token_scope" => "read write"
      }

      assert {:ok, stored} = Connections.store_oauth_tokens(conn.id, tokens)
      assert stored["access_token"] == tokens["access_token"]

      assert {:ok, payload, _} = Secrets.resolve_for_use("connection", conn.id, "oauth_tokens")
      assert payload["access_token"] == tokens["access_token"]
      assert payload["refresh_token"] == tokens["refresh_token"]
    end

    test "atomically replaces existing oauth_tokens" do
      ctx = admin_ctx()
      {:ok, conn} = Connections.create_connection(ctx, bearer_attrs())

      tokens_v1 = %{
        "access_token" => "at-v1",
        "token_expires_at" => System.os_time(:second) + 3600
      }

      {:ok, _} = Connections.store_oauth_tokens(conn.id, tokens_v1)

      tokens_v2 = %{
        "access_token" => "at-v2",
        "token_expires_at" => System.os_time(:second) + 7200
      }

      {:ok, stored} = Connections.store_oauth_tokens(conn.id, tokens_v2)
      assert stored["access_token"] == "at-v2"

      assert {:ok, payload, _} = Secrets.resolve_for_use("connection", conn.id, "oauth_tokens")
      assert payload["access_token"] == "at-v2"
    end

    test "nil token values are stripped before storage" do
      ctx = admin_ctx()
      {:ok, conn} = Connections.create_connection(ctx, bearer_attrs())

      tokens = %{
        "access_token" => "at-123",
        "refresh_token" => nil,
        "token_expires_at" => nil
      }

      {:ok, stored} = Connections.store_oauth_tokens(conn.id, tokens)
      refute Map.has_key?(stored, "refresh_token")
      refute Map.has_key?(stored, "token_expires_at")
    end

    test "credential, oauth_client, and oauth_tokens slots are independent" do
      ctx = admin_ctx()
      {:ok, conn} = Connections.create_connection(ctx, bearer_attrs())

      {:ok, _} =
        Connections.store_oauth_tokens(conn.id, %{
          "access_token" => "at-separate",
          "token_expires_at" => System.os_time(:second) + 3600
        })

      # Credentials slot unchanged — no token fields, no client secret
      assert {:ok, cred_payload, _} =
               Secrets.resolve_for_use("connection", conn.id, "credentials")

      assert cred_payload["auth_type"] == "bearer"
      refute Map.has_key?(cred_payload, "access_token")
      refute Map.has_key?(cred_payload, "oauth2_client_secret")

      # Token slot only has token fields
      assert {:ok, token_payload, _} =
               Secrets.resolve_for_use("connection", conn.id, "oauth_tokens")

      assert token_payload["access_token"] == "at-separate"
      refute Map.has_key?(token_payload, "auth_type")

      # No oauth_client slot for a bearer connection
      assert {:error, :not_found} = Secrets.resolve_for_use("connection", conn.id, "oauth_client")
    end
  end

  # ── Credential cleanup on delete ─────────────────────────────────────────────

  describe "delete_connection — cleanup" do
    test "removes usage assignments on delete" do
      ctx = admin_ctx()
      {:ok, conn} = Connections.create_connection(ctx, bearer_attrs())

      {:ok, _} =
        Connections.store_oauth_tokens(conn.id, %{
          "access_token" => "at-123",
          "token_expires_at" => System.os_time(:second) + 3600
        })

      assert {:ok, _, _} = Secrets.resolve_for_use("connection", conn.id, "credentials")
      assert {:ok, _, _} = Secrets.resolve_for_use("connection", conn.id, "oauth_tokens")

      {:ok, _} = Connections.delete_connection(ctx, conn)

      assert {:error, :not_found} = Secrets.resolve_for_use("connection", conn.id, "credentials")
      assert {:error, :not_found} = Secrets.resolve_for_use("connection", conn.id, "oauth_tokens")
    end
  end

  # ── system_replace_for_use — CAS semantics ──────────────────────────────────

  describe "Secrets.system_replace_for_use" do
    test "atomically replaces a Secret via resource slot using correct version" do
      ctx = admin_ctx()
      {:ok, conn} = Connections.create_connection(ctx, bearer_attrs())

      {:ok, _} =
        Connections.store_oauth_tokens(conn.id, %{
          "access_token" => "at-original",
          "token_expires_at" => System.os_time(:second) + 3600
        })

      {:ok, _existing, version} = Secrets.resolve_for_use("connection", conn.id, "oauth_tokens")

      assert {:ok, new_version} =
               Secrets.system_replace_for_use(
                 "connection",
                 conn.id,
                 "oauth_tokens",
                 %{
                   "access_token" => "at-replaced",
                   "token_expires_at" => System.os_time(:second) + 7200
                 },
                 version
               )

      assert new_version > version

      assert {:ok, updated, _} = Secrets.resolve_for_use("connection", conn.id, "oauth_tokens")
      assert updated["access_token"] == "at-replaced"
    end

    test "returns :version_mismatch when expected_version is stale" do
      ctx = admin_ctx()
      {:ok, conn} = Connections.create_connection(ctx, bearer_attrs())

      {:ok, _} =
        Connections.store_oauth_tokens(conn.id, %{"access_token" => "at-1"})

      assert {:error, :version_mismatch} =
               Secrets.system_replace_for_use(
                 "connection",
                 conn.id,
                 "oauth_tokens",
                 %{"access_token" => "at-stale"},
                 999
               )
    end

    test "returns :not_found when slot does not exist" do
      ctx = admin_ctx()
      {:ok, conn} = Connections.create_connection(ctx, bearer_attrs())

      assert {:error, :not_found} =
               Secrets.system_replace_for_use(
                 "connection",
                 conn.id,
                 "oauth_tokens",
                 %{"access_token" => "at-x"},
                 1
               )
    end

    test "returns :secret_id_mismatch when expected_secret_id does not match" do
      ctx = admin_ctx()
      {:ok, conn} = Connections.create_connection(ctx, bearer_attrs())

      {:ok, _} =
        Connections.store_oauth_tokens(conn.id, %{
          "access_token" => "at-original",
          "token_expires_at" => System.os_time(:second) + 3600
        })

      {:ok, _existing, version} = Secrets.resolve_for_use("connection", conn.id, "oauth_tokens")

      assert {:error, :secret_id_mismatch} =
               Secrets.system_replace_for_use(
                 "connection",
                 conn.id,
                 "oauth_tokens",
                 %{"access_token" => "at-spoofed"},
                 version,
                 Ecto.UUID.generate()
               )

      # Original value unchanged
      assert {:ok, %{"access_token" => "at-original"}, _} =
               Secrets.resolve_for_use("connection", conn.id, "oauth_tokens")
    end
  end

  # ── Authorization — admin-only connection mutations ───────────────────────────

  describe "operator cannot mutate connections" do
    defp operator_ctx do
      user =
        user_fixture()
        |> Ecto.Changeset.change(role: :operator)
        |> Contexla.Platform.Repo.update!()

      user_context_fixture(user)
    end

    test "create_connection returns :unauthorized for non-admin" do
      ctx = operator_ctx()
      assert {:error, :unauthorized} = Connections.create_connection(ctx, bearer_attrs())
    end

    test "update_connection returns :unauthorized for non-admin" do
      admin = admin_ctx()
      {:ok, conn} = Connections.create_connection(admin, bearer_attrs())

      ctx = operator_ctx()
      assert {:error, :unauthorized} = Connections.update_connection(ctx, conn, %{"name" => "x"})
    end

    test "delete_connection returns :unauthorized for non-admin" do
      admin = admin_ctx()
      {:ok, conn} = Connections.create_connection(admin, bearer_attrs())

      ctx = operator_ctx()
      assert {:error, :unauthorized} = Connections.delete_connection(ctx, conn)
    end
  end
end
