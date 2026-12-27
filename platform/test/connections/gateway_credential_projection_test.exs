defmodule Contexla.Platform.Connections.GatewayCredentialProjectionTest do
  @moduledoc """
  Phase 3 acceptance test: Gateway credential projection contract.

  Verifies that credentials stored in the Secrets domain are correctly projected
  into the connection struct at dispatch time, and that security invariants hold:

  - Connections table never holds credential values after migration.
  - Each credential slot (credentials, oauth_client, oauth_tokens) stores only
    the fields it owns; no cross-contamination between slots.
  - The combined per-slot payloads form the complete map the connector receives.
  - receive_webhook fails closed when the credentials slot is disabled.
  - The oauth_client slot can be shared across connections; a rotation propagates
    to all connections that reference the same Secret.
  """

  use Contexla.Platform.Test.Support.DataCase, async: true

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Platform.{Connections, Secrets}
  alias Contexla.Platform.Connections.Gateway

  defp admin_ctx, do: user_context_fixture(admin_fixture())
  defp unique_name, do: "GW Projection #{System.unique_integer([:positive])}"

  defp oauth2_attrs(overrides \\ %{}) do
    Map.merge(
      %{
        "name" => unique_name(),
        "connector_key" => "http",
        "settings" => %{"oauth2_client_id" => "client-#{System.unique_integer()}"},
        "credentials" => %{
          "auth_type" => "oauth2",
          "oauth2_client_secret" => "cs-#{System.unique_integer()}"
        }
      },
      overrides
    )
  end

  # ── OAuth2 three-slot projection ──────────────────────────────────────────────

  describe "OAuth2 three-slot projection" do
    test "each slot contains only the fields it owns" do
      ctx = admin_ctx()
      {:ok, conn} = Connections.create_connection(ctx, oauth2_attrs())

      tokens = %{
        "access_token" => "at-#{System.unique_integer()}",
        "refresh_token" => "rt-#{System.unique_integer()}",
        "token_expires_at" => System.os_time(:second) + 3600,
        "token_scope" => "read write"
      }

      {:ok, _} = Connections.store_oauth_tokens(conn.id, tokens)

      # credentials slot: only static auth config
      assert {:ok, cred_payload, _} =
               Secrets.resolve_for_use("connection", conn.id, "credentials")

      assert cred_payload["auth_type"] == "oauth2"
      refute Map.has_key?(cred_payload, "oauth2_client_secret")
      refute Map.has_key?(cred_payload, "access_token")

      # oauth_client slot: only the client secret
      assert {:ok, client_payload, _} =
               Secrets.resolve_for_use("connection", conn.id, "oauth_client")

      assert Map.has_key?(client_payload, "oauth2_client_secret")
      refute Map.has_key?(client_payload, "auth_type")
      refute Map.has_key?(client_payload, "access_token")

      # oauth_tokens slot: only runtime tokens
      assert {:ok, token_payload, _} =
               Secrets.resolve_for_use("connection", conn.id, "oauth_tokens")

      assert Map.has_key?(token_payload, "access_token")
      assert Map.has_key?(token_payload, "refresh_token")
      refute Map.has_key?(token_payload, "auth_type")
      refute Map.has_key?(token_payload, "oauth2_client_secret")
    end

    test "combined projection covers all fields the connector needs for OAuth2 refresh" do
      ctx = admin_ctx()
      client_secret = "cs-#{System.unique_integer()}"
      access_token = "at-#{System.unique_integer()}"
      refresh_token = "rt-#{System.unique_integer()}"
      expires_at = System.os_time(:second) + 3600

      {:ok, conn} =
        Connections.create_connection(
          ctx,
          oauth2_attrs(%{
            "credentials" => %{"auth_type" => "oauth2", "oauth2_client_secret" => client_secret}
          })
        )

      {:ok, _} =
        Connections.store_oauth_tokens(conn.id, %{
          "access_token" => access_token,
          "refresh_token" => refresh_token,
          "token_expires_at" => expires_at
        })

      # Reconstruct the merged map the connector would receive via with_credentials
      {:ok, creds, _} = Secrets.resolve_for_use("connection", conn.id, "credentials")
      {:ok, oauth_client, _} = Secrets.resolve_for_use("connection", conn.id, "oauth_client")
      {:ok, oauth_tokens, _} = Secrets.resolve_for_use("connection", conn.id, "oauth_tokens")

      # Merge order matches Gateway.with_credentials:
      # static → merge oauth_client → merge oauth_tokens (tokens win on conflict)
      projected = creds |> Map.merge(oauth_client) |> Map.merge(oauth_tokens)

      # The connector can read everything needed for the OAuth2 refresh flow:
      # client_id comes from settings, all other required fields are in projected
      assert projected["auth_type"] == "oauth2"
      assert projected["oauth2_client_secret"] == client_secret
      assert projected["access_token"] == access_token
      assert projected["refresh_token"] == refresh_token
      assert projected["token_expires_at"] == expires_at
    end

    test "connections table never holds credential values" do
      ctx = admin_ctx()
      {:ok, conn} = Connections.create_connection(ctx, oauth2_attrs())

      # Store tokens
      {:ok, _} = Connections.store_oauth_tokens(conn.id, %{"access_token" => "at-secret"})

      # Reload from DB — credentials column must remain empty
      {:ok, fresh} = Connections.fetch_connection(conn.id)
      assert (fresh.credentials || %{}) == %{}
    end
  end

  # ── Webhook fail-closed ───────────────────────────────────────────────────────

  describe "webhook fail-closed" do
    test "disabled credentials slot rejects receive_webhook before connector lookup" do
      ctx = admin_ctx()

      {:ok, conn} =
        Connections.create_connection(ctx, %{
          "name" => unique_name(),
          "connector_key" => "http",
          "settings" => %{"endpoint" => "https://api.example.com"},
          "credentials" => %{"auth_type" => "bearer", "signing_secret" => "hmac-secret"}
        })

      # Disable the credentials Secret
      {:ok, %{secret_id: secret_id}} =
        Secrets.get_usage_for_slot("connection", conn.id, "credentials")

      :ok = Secrets.disable(ctx, secret_id)

      request = %{headers: [{"x-signature", "invalid"}], body: "{}", params: %{}}

      # Must fail with a credential resolution error — NOT an unknown_connector error.
      # The credential check fires before BundleRegistry is consulted, so the error
      # here proves fail-closed behavior: a disabled signing key causes rejection.
      result = Gateway.receive_webhook(request, conn)
      assert {:error, {:credential_resolution_failed, :disabled}} = result
    end

    test "connection with no credentials passes credential check and fails at connector lookup" do
      ctx = admin_ctx()

      {:ok, conn} =
        Connections.create_connection(ctx, %{
          "name" => unique_name(),
          "connector_key" => "http",
          "settings" => %{"endpoint" => "https://public.example.com"}
        })

      # No credentials slot configured — anonymous webhook
      assert {:error, :not_found} = Secrets.resolve_for_use("connection", conn.id, "credentials")

      request = %{headers: [], body: "{}", params: %{}}
      result = Gateway.receive_webhook(request, conn)

      # Passes credential check (no signing key → no fail-closed) but fails because
      # no connector is registered in the test environment.
      assert {:error, {:unknown_connector, "http"}} = result
    end
  end

  # ── Shared oauth_client Secret ────────────────────────────────────────────────

  describe "shared oauth_client Secret" do
    test "single oauth_client Secret can be assigned to multiple connections" do
      ctx = admin_ctx()
      client_secret = "shared-cs-#{System.unique_integer()}"

      # Create two separate OAuth connections that share the same client credentials
      {:ok, conn1} =
        Connections.create_connection(
          ctx,
          oauth2_attrs(%{
            "credentials" => %{"auth_type" => "oauth2", "oauth2_client_secret" => client_secret}
          })
        )

      {:ok, conn2} =
        Connections.create_connection(
          ctx,
          oauth2_attrs(%{
            "credentials" => %{"auth_type" => "oauth2", "oauth2_client_secret" => client_secret}
          })
        )

      # Both connections resolve the same client secret value
      assert {:ok, %{"oauth2_client_secret" => ^client_secret}, _} =
               Secrets.resolve_for_use("connection", conn1.id, "oauth_client")

      assert {:ok, %{"oauth2_client_secret" => ^client_secret}, _} =
               Secrets.resolve_for_use("connection", conn2.id, "oauth_client")
    end

    test "rotating shared oauth_client Secret via system_replace_for_use propagates to all connections" do
      ctx = admin_ctx()
      original_secret = "original-cs-#{System.unique_integer()}"
      rotated_secret = "rotated-cs-#{System.unique_integer()}"

      # Create the shared Secret once and assign it to both connections
      {:ok, shared_meta} =
        Secrets.create(
          ctx,
          %{
            name: "shared-oauth-client-#{System.unique_integer()}",
            description: "Shared OAuth client"
          },
          %{"oauth2_client_secret" => original_secret}
        )

      {:ok, conn1} =
        Connections.create_connection(ctx, %{
          "name" => unique_name(),
          "connector_key" => "http",
          "settings" => %{"oauth2_client_id" => "client-id"}
        })

      {:ok, conn2} =
        Connections.create_connection(ctx, %{
          "name" => unique_name(),
          "connector_key" => "http",
          "settings" => %{"oauth2_client_id" => "client-id"}
        })

      {:ok, _} = Secrets.assign(ctx, shared_meta.id, "connection", conn1.id, "oauth_client")
      {:ok, _} = Secrets.assign(ctx, shared_meta.id, "connection", conn2.id, "oauth_client")

      # Both connections start with the original value
      assert {:ok, %{"oauth2_client_secret" => ^original_secret}, version} =
               Secrets.resolve_for_use("connection", conn1.id, "oauth_client")

      # Rotate via conn1's slot — updates the shared Secret
      assert {:ok, _new_version} =
               Secrets.system_replace_for_use(
                 "connection",
                 conn1.id,
                 "oauth_client",
                 %{"oauth2_client_secret" => rotated_secret},
                 version
               )

      # Both connections immediately see the rotated value — same underlying Secret
      assert {:ok, %{"oauth2_client_secret" => ^rotated_secret}, _} =
               Secrets.resolve_for_use("connection", conn1.id, "oauth_client")

      assert {:ok, %{"oauth2_client_secret" => ^rotated_secret}, _} =
               Secrets.resolve_for_use("connection", conn2.id, "oauth_client")
    end
  end

  # ── credentials_secret_id rebind ─────────────────────────────────────────────

  describe "credentials_secret_id — assign existing Secret to credentials slot" do
    test "passing credentials_secret_id rebinds the credentials slot without touching other slots" do
      ctx = admin_ctx()

      # First create a standalone named Secret (e.g. one created in Browsing or Secrets UI)
      {:ok, named_meta} =
        Secrets.create(
          ctx,
          %{name: "named-cred-#{System.unique_integer()}", description: "Shared credential"},
          %{"auth_type" => "bearer", "token" => "named-secret-token"}
        )

      # Create the connection with inline credentials first
      {:ok, conn} =
        Connections.create_connection(ctx, %{
          "name" => unique_name(),
          "connector_key" => "http",
          "settings" => %{"endpoint" => "https://api.example.com"},
          "credentials" => %{"auth_type" => "bearer", "token" => "original-token"}
        })

      # Verify original credentials slot
      assert {:ok, %{"token" => "original-token"}, _} =
               Secrets.resolve_for_use("connection", conn.id, "credentials")

      # Rebind to the named Secret via update_connection with credentials_secret_id
      {:ok, _} =
        Connections.update_connection(ctx, conn, %{
          "credentials_secret_id" => named_meta.id
        })

      # Credentials slot now points to the named Secret
      assert {:ok, %{"auth_type" => "bearer", "token" => "named-secret-token"}, _} =
               Secrets.resolve_for_use("connection", conn.id, "credentials")
    end
  end
end
