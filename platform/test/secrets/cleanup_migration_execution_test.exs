# The cleanup migration lives in priv/ and is not compiled as part of the app.
Code.require_file(
  Path.join([
    __DIR__,
    "../../priv/repo/cleanup_migrations/20261229000002_drop_connection_credentials_column.exs"
  ])
)

defmodule Contexla.Platform.Secrets.CleanupMigrationExecutionTest do
  @moduledoc """
  Verifies cleanup migration 20261229000002 behavior.

  Guard tests call Migration.up/0 directly — the guard raises before the ALTER
  TABLE line so no migration runner is required.

  DDL tests use PostgreSQL's transactional DDL capability: ALTER TABLE runs
  inside the SQL sandbox transaction and is automatically rolled back when the
  test ends, leaving the schema unchanged.
  """

  use Contexla.Platform.Test.Support.DataCase, async: false

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Platform.Repo
  alias Contexla.Platform.{Connections, Secrets}

  alias Contexla.Platform.Repo.Migrations.DropConnectionCredentialsColumn, as: Migration

  defp admin_ctx, do: user_context_fixture(admin_fixture())
  defp unique_name, do: "MigExec #{System.unique_integer([:positive])}"

  defp column_exists? do
    result =
      Ecto.Adapters.SQL.query!(
        Repo,
        "SELECT 1 FROM information_schema.columns WHERE table_schema = current_schema() AND table_name = 'connections' AND column_name = 'credentials'",
        []
      )

    result.rows != []
  end

  # ── Guard 2: disabled credentials Secret ─────────────────────────────────────

  describe "guard 2: disabled credentials Secret aborts migration" do
    test "up/0 raises before ALTER TABLE when credentials Secret is disabled" do
      ctx = admin_ctx()

      {:ok, conn} =
        Connections.create_connection(ctx, %{
          "name" => unique_name(),
          "connector_key" => "http",
          "settings" => %{},
          "credentials" => %{"auth_type" => "bearer", "token" => "guard2-tok"}
        })

      {:ok, usage} = Secrets.get_usage_for_slot("connection", conn.id, "credentials")
      :ok = Secrets.disable(ctx, usage.secret_id)

      # up/0 raises at guard 2 — before ALTER TABLE, so no migration runner needed
      assert_raise RuntimeError, ~r/disabled 'credentials' Secret/, fn ->
        Migration.up()
      end

      # Migration was aborted; credentials column must still be present
      assert column_exists?()
    end
  end

  # ── Guard 3: disabled oauth_client Secret ─────────────────────────────────────

  describe "guard 3: disabled oauth_client Secret aborts migration" do
    test "up/0 raises before ALTER TABLE when oauth_client Secret is disabled" do
      ctx = admin_ctx()

      {:ok, conn} =
        Connections.create_connection(ctx, %{
          "name" => unique_name(),
          "connector_key" => "http",
          "settings" => %{"oauth2_client_id" => "cid-g3"},
          "credentials" => %{"auth_type" => "oauth2", "oauth2_client_secret" => "cs-g3"}
        })

      {:ok, usage} = Secrets.get_usage_for_slot("connection", conn.id, "oauth_client")
      :ok = Secrets.disable(ctx, usage.secret_id)

      assert_raise RuntimeError, ~r/disabled 'oauth_client' Secret/, fn ->
        Migration.up()
      end

      assert column_exists?()
    end
  end

  # ── DDL execution ─────────────────────────────────────────────────────────────

  describe "DDL execution: credentials column drop and Secrets preservation" do
    test "credentials column is dropped — credentials Secrets slot survives" do
      ctx = admin_ctx()

      {:ok, conn} =
        Connections.create_connection(ctx, %{
          "name" => unique_name(),
          "connector_key" => "http",
          "settings" => %{},
          "credentials" => %{"auth_type" => "bearer", "token" => "ddl-tok"}
        })

      assert {:ok, _, _} = Secrets.resolve_for_use("connection", conn.id, "credentials")
      assert column_exists?()

      # Same DDL the migration produces; runs inside the sandbox transaction and is
      # rolled back automatically — no permanent schema change.
      Ecto.Adapters.SQL.query!(Repo, "ALTER TABLE connections DROP COLUMN credentials", [])

      refute column_exists?()

      # Secrets tables are unaffected — credentials slot still resolves
      assert {:ok, cred_payload, _} =
               Secrets.resolve_for_use("connection", conn.id, "credentials")

      assert cred_payload["auth_type"] == "bearer"
    end

    test "OAuth token-state Secrets survive credentials column drop" do
      ctx = admin_ctx()

      {:ok, conn} =
        Connections.create_connection(ctx, %{
          "name" => unique_name(),
          "connector_key" => "http",
          "settings" => %{"oauth2_client_id" => "cid-#{System.unique_integer()}"},
          "credentials" => %{
            "auth_type" => "oauth2",
            "oauth2_client_secret" => "cs-#{System.unique_integer()}"
          }
        })

      # Assign an oauth_tokens Secret — simulates a live OAuth session state
      {:ok, token_secret} =
        Secrets.create(
          ctx,
          %{name: "tokens-#{System.unique_integer()}", description: ""},
          %{"access_token" => "at-live", "token_type" => "Bearer", "expires_in" => 3600}
        )

      {:ok, _} = Secrets.assign(ctx, token_secret.id, "connection", conn.id, "oauth_tokens")

      # All three slots present before migration
      assert {:ok, _, _} = Secrets.resolve_for_use("connection", conn.id, "credentials")
      assert {:ok, _, _} = Secrets.resolve_for_use("connection", conn.id, "oauth_client")

      assert {:ok, tokens_before, _} =
               Secrets.resolve_for_use("connection", conn.id, "oauth_tokens")

      assert tokens_before["access_token"] == "at-live"

      Ecto.Adapters.SQL.query!(Repo, "ALTER TABLE connections DROP COLUMN credentials", [])

      refute column_exists?()

      # All three Secret slots survive — Secrets live in separate tables unrelated
      # to the credentials column
      assert {:ok, _, _} = Secrets.resolve_for_use("connection", conn.id, "credentials")
      assert {:ok, _, _} = Secrets.resolve_for_use("connection", conn.id, "oauth_client")

      assert {:ok, tokens_after, _} =
               Secrets.resolve_for_use("connection", conn.id, "oauth_tokens")

      assert tokens_after["access_token"] == "at-live"
    end
  end
end
