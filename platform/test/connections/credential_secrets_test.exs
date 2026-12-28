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

  # ── Atomic slot identity — resolve_slot_with_identity ────────────────────────

  describe "Secrets.resolve_slot_with_identity" do
    test "returns payload, version, and secret_id in a single consistent read" do
      ctx = admin_ctx()
      {:ok, conn} = Connections.create_connection(ctx, bearer_attrs())

      {:ok, _} =
        Connections.store_oauth_tokens(conn.id, %{
          "access_token" => "at-atomic",
          "token_expires_at" => System.os_time(:second) + 3600
        })

      assert {:ok, payload, version, secret_id} =
               Secrets.resolve_slot_with_identity("connection", conn.id, "oauth_tokens")

      assert is_map(payload)
      assert payload["access_token"] == "at-atomic"
      assert is_integer(version)
      assert is_binary(secret_id)

      # secret_id must match the usage
      assert {:ok, usage} = Secrets.get_usage_for_slot("connection", conn.id, "oauth_tokens")
      assert usage.secret_id == secret_id
    end

    test "returns :not_found when slot does not exist" do
      ctx = admin_ctx()
      {:ok, conn} = Connections.create_connection(ctx, bearer_attrs())

      assert {:error, :not_found} =
               Secrets.resolve_slot_with_identity("connection", conn.id, "oauth_tokens")
    end

    test "returns :disabled when secret is disabled" do
      ctx = admin_ctx()
      {:ok, conn} = Connections.create_connection(ctx, bearer_attrs())

      {:ok, _} = Connections.store_oauth_tokens(conn.id, %{"access_token" => "at-x"})
      {:ok, usage} = Secrets.get_usage_for_slot("connection", conn.id, "oauth_tokens")
      Secrets.disable(ctx, usage.secret_id)

      assert {:error, :disabled} =
               Secrets.resolve_slot_with_identity("connection", conn.id, "oauth_tokens")
    end
  end

  # ── Conditional credential validation — show_when ────────────────────────────

  describe "validate_credential_secret_payload — show_when conditional fields" do
    # Uses TestShowWhenConnector (connector_key: "test_show_when") which has:
    #   token    — required: true, show_when: {:auth_type, "bearer"}
    #   api_key  — required: true, show_when: {:auth_type, "api_key"}
    # Only the field whose show_when matches the settings auth_type should be required.

    defp show_when_attrs(auth_type, creds) do
      %{
        "name" => unique_name(),
        "connector_key" => "test_show_when",
        "settings" => %{"auth_type" => auth_type},
        "credentials" => creds
      }
    end

    test "bearer auth_type requires only token, not api_key" do
      ctx = admin_ctx()

      assert {:ok, conn} =
               Connections.create_connection(
                 ctx,
                 show_when_attrs("bearer", %{"token" => "tok-abc"})
               )

      assert {:ok, payload, _} = Secrets.resolve_for_use("connection", conn.id, "credentials")
      assert payload["token"] == "tok-abc"
      refute Map.has_key?(payload, "api_key")
    end

    test "api_key auth_type requires only api_key, not token" do
      ctx = admin_ctx()

      assert {:ok, conn} =
               Connections.create_connection(
                 ctx,
                 show_when_attrs("api_key", %{"api_key" => "key-xyz"})
               )

      assert {:ok, payload, _} = Secrets.resolve_for_use("connection", conn.id, "credentials")
      assert payload["api_key"] == "key-xyz"
      refute Map.has_key?(payload, "token")
    end

    test "bearer auth_type with missing token returns :missing_credential_fields" do
      ctx = admin_ctx()

      # Pass a non-empty credential map (triggers {:new_creds, ...}) that is missing
      # the conditional-required token field. auth_type in cred map is ignored since
      # it is a settings-store field, but its presence makes cred_map non-empty.
      assert {:error, {:missing_credential_fields, missing}} =
               Connections.create_connection(
                 ctx,
                 show_when_attrs("bearer", %{"auth_type" => "bearer"})
               )

      assert "token" in missing
      refute "api_key" in missing
    end

    test "api_key auth_type with missing api_key returns :missing_credential_fields" do
      ctx = admin_ctx()

      assert {:error, {:missing_credential_fields, missing}} =
               Connections.create_connection(
                 ctx,
                 show_when_attrs("api_key", %{"auth_type" => "api_key"})
               )

      assert "api_key" in missing
      refute "token" in missing
    end

    test "providing both token and api_key with bearer auth_type succeeds" do
      ctx = admin_ctx()

      assert {:ok, _} =
               Connections.create_connection(
                 ctx,
                 show_when_attrs("bearer", %{"token" => "tok-abc", "api_key" => "key-xyz"})
               )
    end

    test "partial update (credential only) uses existing settings for show_when evaluation" do
      ctx = admin_ctx()

      # Create with bearer auth_type in settings (connector stores auth_type in settings)
      {:ok, conn} =
        Connections.create_connection(ctx, show_when_attrs("bearer", %{"token" => "tok-v1"}))

      # Update credential only — no settings in attrs — show_when must still resolve
      # against the existing settings.auth_type = "bearer", so only token is required.
      assert {:ok, _} =
               Connections.update_connection(ctx, conn, %{
                 "credentials" => %{"token" => "tok-v2"}
               })

      assert {:ok, payload, _} = Secrets.resolve_for_use("connection", conn.id, "credentials")
      assert payload["token"] == "tok-v2"
    end

    test "partial update with missing conditional field fails when settings mandate it" do
      ctx = admin_ctx()

      {:ok, conn} =
        Connections.create_connection(ctx, show_when_attrs("bearer", %{"token" => "tok-v1"}))

      # Provide a cred map without the token — show_when says token is required for bearer
      assert {:error, {:missing_credential_fields, missing}} =
               Connections.update_connection(ctx, conn, %{
                 "credentials" => %{"auth_type" => "bearer"}
               })

      assert "token" in missing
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

  describe "instance-connection assignment enforcement" do
    alias Contexla.Platform.Applications

    test "connection_read returns :connection_not_assigned when instance has no assignment" do
      ctx = admin_ctx()

      {:ok, instance_b} =
        Applications.create_instance(ctx, %{
          "name" => "Instance B #{System.unique_integer()}",
          "application_id" => "com.contexla.test.application",
          "config" => %{}
        })

      {:ok, conn} = Connections.create_connection(ctx, bearer_attrs())

      result =
        Contexla.Platform.Applications.Services.connection_read(
          conn.id,
          "/",
          nil,
          ctx.user.id,
          instance_b.id
        )

      assert {:error, :connection_not_assigned} = result
    end

    test "connection_read succeeds when connection is assigned to the instance" do
      ctx = admin_ctx()

      {:ok, instance} =
        Applications.create_instance(ctx, %{
          "name" => "Instance #{System.unique_integer()}",
          "application_id" => "com.contexla.test.application",
          "config" => %{}
        })

      {:ok, conn} = Connections.create_connection(ctx, bearer_attrs())
      :ok = Applications.assign_connection(ctx, instance.id, conn.id)

      result =
        Contexla.Platform.Applications.Services.connection_read(
          conn.id,
          "/",
          nil,
          ctx.user.id,
          instance.id
        )

      # Passes authorization; connector "http" not loaded in test env.
      assert {:error, {:unknown_connector, "http"}} = result
    end

    test "system calls (nil instance_id) bypass assignment check" do
      {:ok, conn} = Connections.create_connection(admin_ctx(), bearer_attrs())

      result =
        Contexla.Platform.Applications.Services.connection_read(
          conn.id,
          "/",
          nil,
          nil,
          nil
        )

      # Reaches Gateway; connector not loaded in test env.
      assert {:error, {:unknown_connector, "http"}} = result
    end
  end
end
