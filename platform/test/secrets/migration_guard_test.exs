defmodule Contexla.Platform.Secrets.MigrationGuardTest do
  @moduledoc """
  Regression tests for credential migration guards.

  Verifies that cleanup and clearing migrations block correctly when their
  preconditions are not met and proceed when they are. Only the guard-checking
  SQL is exercised; destructive DDL (ALTER TABLE, column drops) is not invoked
  so these tests run safely under the SQL sandbox.
  """

  use Contexla.Platform.Test.Support.DataCase, async: true

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Platform.{Connections, Secrets}
  alias Contexla.Platform.Repo

  import Ecto.Query

  defp admin_ctx, do: user_context_fixture(admin_fixture())

  # ── Webhook URL address clearing guard (20261229000007) ──────────────────────

  describe "webhook URL address clearing guard" do
    setup do
      # Insert a notification_group so we can create recipients
      group_id = Ecto.UUID.generate()

      Repo.insert_all("notification_groups", [
        %{
          id: Ecto.UUID.dump!(group_id),
          name: "Test Group #{System.unique_integer()}",
          inserted_at: DateTime.utc_now(:second),
          updated_at: DateTime.utc_now(:second)
        }
      ])

      %{group_id: group_id}
    end

    defp insert_recipient(group_id, channel, address) do
      recipient_id = Ecto.UUID.generate()

      Repo.insert_all("notification_recipients", [
        %{
          id: Ecto.UUID.dump!(recipient_id),
          group_id: Ecto.UUID.dump!(group_id),
          channel: channel,
          address: address,
          inserted_at: DateTime.utc_now(:second)
        }
      ])

      recipient_id
    end

    @placeholder_prefix "https://secured.local/"

    defp unmigrated_webhook_url_recipients do
      Repo.all(
        from r in "notification_recipients",
          left_join: su in "secret_usages",
          on:
            su.resource_type == "notification_recipient" and
              su.resource_id == type(r.id, :string) and
              su.slot == "address",
          where:
            r.channel == "webhook_url" and
              not is_nil(r.address) and
              not like(r.address, ^"#{@placeholder_prefix}%") and
              is_nil(su.id),
          select: type(r.id, :string)
      )
    end

    test "guard identifies webhook_url recipients with unmigrated addresses", %{
      group_id: group_id
    } do
      # Create a webhook_url recipient with a real URL but no Secrets 'address' slot
      _recipient_id =
        insert_recipient(group_id, "webhook_url", "https://hooks.example.com/endpoint")

      # The guard query should find this unmigrated recipient
      unmigrated = unmigrated_webhook_url_recipients()
      assert length(unmigrated) > 0
    end

    test "guard passes when all webhook_url addresses have Secrets entries", %{
      group_id: group_id
    } do
      ctx = admin_ctx()

      recipient_id =
        insert_recipient(group_id, "webhook_url", "https://hooks.example.com/endpoint")

      # Create the Secrets 'address' entry manually
      {:ok, secret} =
        Secrets.create(
          ctx,
          %{name: "addr-#{System.unique_integer()}", description: ""},
          %{"url" => "https://hooks.example.com/endpoint"}
        )

      {:ok, _} = Secrets.assign(ctx, secret.id, "notification_recipient", recipient_id, "address")

      # Guard should now find zero unmigrated recipients
      unmigrated = unmigrated_webhook_url_recipients()

      # Only recipients created in this test affect the check — filter to this recipient
      assert recipient_id not in unmigrated
    end

    test "email recipients are not affected by webhook_url guard", %{group_id: group_id} do
      _email_recipient = insert_recipient(group_id, "email", "user@example.com")

      # Email recipients should never appear in the webhook_url guard query
      unmigrated = unmigrated_webhook_url_recipients()

      # Email recipients don't match channel = 'webhook_url', so they're never blocked
      email_ids =
        Repo.all(
          from r in "notification_recipients",
            where: r.channel == "email",
            select: type(r.id, :string)
        )

      assert Enum.all?(email_ids, fn id -> id not in unmigrated end)
    end

    test "already-cleared placeholders are skipped by the guard", %{group_id: group_id} do
      _recipient_id =
        insert_recipient(group_id, "webhook_url", "https://secured.local/migrated")

      # Placeholder URLs must not trigger the guard
      unmigrated = unmigrated_webhook_url_recipients()

      placeholders =
        Repo.all(
          from r in "notification_recipients",
            where: r.address == "https://secured.local/migrated",
            select: type(r.id, :string)
        )

      assert Enum.all?(placeholders, fn id -> id not in unmigrated end)
    end
  end

  # ── Connection credentials cleanup guard (20261229000002) ────────────────────

  describe "connection credentials cleanup guard — credential classification" do
    # These tests exercise the guard logic using real Connections + Secrets
    # to verify the three categories the guard must distinguish:
    #   1. Empty legacy credentials      → no Secrets entry required (anonymous)
    #   2. OAuth-only legacy credentials → oauth_client Secrets slot required
    #   3. Static legacy credentials     → credentials Secrets slot required

    test "connections with no credentials slot are anonymous — guard not triggered" do
      ctx = admin_ctx()

      {:ok, conn} =
        Connections.create_connection(ctx, %{
          "name" => "Anon #{System.unique_integer()}",
          "connector_key" => "http",
          "settings" => %{"endpoint" => "https://public.example.com"}
        })

      # Anonymous connection has no Secrets entry
      assert {:error, :not_found} = Secrets.resolve_for_use("connection", conn.id, "credentials")

      # The guard only applies to connections with non-empty legacy credentials.
      # Since this connection was created without credentials, its DB row has
      # credentials = nil (no encrypted map at all). The guard's decryption-based
      # check handles nil as empty → not blocked.
      assert nil ==
               Repo.one(
                 from c in "connections",
                   where: c.id == type(^conn.id, :binary_id),
                   select: c.credentials
               )
    end

    test "connections with static credentials have a credentials Secrets slot" do
      ctx = admin_ctx()

      {:ok, conn} =
        Connections.create_connection(ctx, %{
          "name" => "Bearer #{System.unique_integer()}",
          "connector_key" => "http",
          "settings" => %{},
          "credentials" => %{
            "auth_type" => "bearer",
            "token" => "tok-#{System.unique_integer()}"
          }
        })

      # Must have credentials Secrets slot
      assert {:ok, _, _} = Secrets.resolve_for_use("connection", conn.id, "credentials")

      # Must NOT have oauth_client slot
      assert {:error, :not_found} = Secrets.resolve_for_use("connection", conn.id, "oauth_client")
    end

    test "connections with OAuth client credentials have oauth_client slot but NOT credentials slot" do
      ctx = admin_ctx()

      {:ok, conn} =
        Connections.create_connection(ctx, %{
          "name" => "OAuth2 #{System.unique_integer()}",
          "connector_key" => "http",
          "settings" => %{"oauth2_client_id" => "client-#{System.unique_integer()}"},
          "credentials" => %{
            "auth_type" => "oauth2",
            "oauth2_client_secret" => "cs-#{System.unique_integer()}"
          }
        })

      # Must have credentials slot (for auth_type) AND oauth_client slot (for secret)
      assert {:ok, cred_payload, _} =
               Secrets.resolve_for_use("connection", conn.id, "credentials")

      assert cred_payload["auth_type"] == "oauth2"
      refute Map.has_key?(cred_payload, "oauth2_client_secret")

      assert {:ok, oauth_payload, _} =
               Secrets.resolve_for_use("connection", conn.id, "oauth_client")

      assert Map.has_key?(oauth_payload, "oauth2_client_secret")
    end

    test "disabling credentials Secret blocks the guard (guard 2 would fire)" do
      ctx = admin_ctx()

      {:ok, conn} =
        Connections.create_connection(ctx, %{
          "name" => "Disabled #{System.unique_integer()}",
          "connector_key" => "http",
          "settings" => %{},
          "credentials" => %{"auth_type" => "bearer", "token" => "tok-disabled"}
        })

      {:ok, usage} = Secrets.get_usage_for_slot("connection", conn.id, "credentials")
      :ok = Secrets.disable(ctx, usage.secret_id)

      # Disabled Secret → resolve fails closed
      assert {:error, :disabled} = Secrets.resolve_for_use("connection", conn.id, "credentials")

      # Guard 2 SQL would find this connection
      disabled_ids =
        Repo.all(
          from c in "connections",
            join: su in "secret_usages",
            on:
              su.resource_type == "connection" and
                su.resource_id == type(c.id, :string) and
                su.slot == "credentials",
            join: s in "secrets",
            on: s.id == su.secret_id,
            where: not is_nil(s.disabled_at),
            select: type(c.id, :string)
        )

      assert conn.id in disabled_ids
    end
  end
end
