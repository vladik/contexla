defmodule Contexla.Platform.Connections.SessionTest do
  @moduledoc """
  Regression tests for Session GenServer credential-rotation detection,
  health-check reconnect, and cached-session stale fingerprint behavior.

  Uses a minimal in-process connector module so the full BundleRegistry and
  network stack are not required.
  """

  # async: false required because Session.init/1 spawns a process that
  # accesses the Repo; shared sandbox mode (non-async) allows this.
  use Contexla.Platform.Test.Support.DataCase, async: false

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Platform.{Connections, Secrets}
  alias Contexla.Platform.Connections.Gateway.{Session, Sessions}

  # ── Minimal test connector ────────────────────────────────────────────────────

  defmodule TestConnector do
    @behaviour Contexla.Connectors.Sdk.Connector

    @impl true
    def connector_key, do: "test_session_connector"

    @impl true
    def connector_version, do: "1.0.0"

    @impl true
    def label, do: "Test Session Connector"

    @impl true
    def capabilities, do: [:read]

    @impl true
    def settings_fields, do: []

    @impl true
    def read(_params, _state),
      do:
        {:ok,
         %{
           data: %{},
           raw: "",
           checksum: nil,
           excerpt: nil,
           media_type: nil,
           fetched_at: DateTime.utc_now()
         }}

    @impl true
    def open_connection(_connection), do: {:ok, :test_state}
    @impl true
    def check_connection(:test_state), do: :ok
    def check_connection(:bad_state), do: {:error, :connection_lost}
  end

  # ── Helpers ───────────────────────────────────────────────────────────────────

  defp admin_ctx, do: user_context_fixture(admin_fixture())
  defp unique_name, do: "Session Test #{System.unique_integer([:positive])}"

  defp create_bearer_conn(ctx \\ admin_ctx()) do
    Connections.create_connection(ctx, %{
      "name" => unique_name(),
      "connector_key" => "http",
      "settings" => %{"endpoint" => "https://api.example.com"},
      "credentials" => %{
        "auth_type" => "bearer",
        "token" => "tok-#{System.unique_integer()}"
      }
    })
  end

  defp start_session(conn) do
    definition = %{
      entry_module: TestConnector,
      health_check_interval_ms: 60_000
    }

    start_supervised!(
      {Session,
       connection: conn,
       connector_module: definition.entry_module,
       health_check_interval_ms: definition.health_check_interval_ms}
    )
  end

  # ── Credential rotation detection ────────────────────────────────────────────

  describe "credential rotation detection via verify_credentials" do
    test "session opens and snapshots credential identity" do
      ctx = admin_ctx()
      {:ok, conn} = create_bearer_conn(ctx)

      pid = start_session(conn)
      assert Process.alive?(pid)

      # Session started — it snapshots the credentials identity at open time
      assert Session.get_state(pid) == :test_state
    end

    test "session detects credential rotation and stops" do
      ctx = admin_ctx()
      {:ok, conn} = create_bearer_conn(ctx)

      pid = start_session(conn)
      ref = Process.monitor(pid)

      # Rotate the credentials — this creates a new version of the same Secret
      {:ok, _, version} = Secrets.resolve_for_use("connection", conn.id, "credentials")

      {:ok, _new_version} =
        Secrets.system_replace_for_use(
          "connection",
          conn.id,
          "credentials",
          %{"auth_type" => "bearer", "token" => "rotated-token"},
          version
        )

      # Trigger a health check (simulate the check_health message)
      send(pid, :check_health)

      # Session should stop because credentials were rotated
      assert_receive {:DOWN, ^ref, :process, ^pid, {:credentials_revoked, :credentials_rotated}},
                     2000
    end

    test "session detects credential identity change (rebind to new Secret) and stops" do
      ctx = admin_ctx()
      {:ok, conn} = create_bearer_conn(ctx)

      pid = start_session(conn)
      ref = Process.monitor(pid)

      # Rebind to a completely different Secret (identity change, not just version bump)
      {:ok, new_secret} =
        Secrets.create(
          ctx,
          %{name: "replacement-#{System.unique_integer()}", description: ""},
          %{"auth_type" => "bearer", "token" => "replacement-token"}
        )

      {:ok, _} = Secrets.assign(ctx, new_secret.id, "connection", conn.id, "credentials")

      # Trigger health check
      send(pid, :check_health)

      # Session stops because the credential identity changed (different secret_id)
      assert_receive {:DOWN, ^ref, :process, ^pid,
                      {:credentials_revoked, :credentials_identity_changed}},
                     2000
    end

    test "disabling credentials Secret immediately closes the session via PubSub broadcast" do
      ctx = admin_ctx()
      {:ok, conn} = create_bearer_conn(ctx)

      pid = start_session(conn)
      ref = Process.monitor(pid)

      # Secrets.disable broadcasts {:close_session, conn_id} to PubSub — the
      # Session receives it and stops immediately (before any health check).
      {:ok, usage} = Secrets.get_usage_for_slot("connection", conn.id, "credentials")
      :ok = Secrets.disable(ctx, usage.secret_id)

      assert_receive {:DOWN, ^ref, :process, ^pid, :close_session_broadcast}, 2000
    end
  end

  # ── Health-check reconnect ────────────────────────────────────────────────────

  describe "health-check reconnect" do
    defmodule ReconnectConnector do
      @behaviour Contexla.Connectors.Sdk.Connector

      @impl true
      def connector_key, do: "test_reconnect_connector"

      @impl true
      def connector_version, do: "1.0.0"

      @impl true
      def label, do: "Test Reconnect Connector"

      @impl true
      def capabilities, do: [:read]

      @impl true
      def settings_fields, do: []

      @impl true
      def read(_params, _state),
        do:
          {:ok,
           %{
             data: %{},
             raw: "",
             checksum: nil,
             excerpt: nil,
             media_type: nil,
             fetched_at: DateTime.utc_now()
           }}

      @impl true
      def open_connection(_connection), do: {:ok, :connected}
      # First check fails, subsequent checks succeed (reconnect path)
      @impl true
      def check_connection(:bad_state), do: {:error, :connection_lost}
      def check_connection(_), do: :ok
    end

    test "session reconnects and survives when health check fails but credentials are valid" do
      ctx = admin_ctx()
      {:ok, conn} = create_bearer_conn(ctx)

      pid =
        start_supervised!(
          {Session,
           connection: conn,
           connector_module: ReconnectConnector,
           health_check_interval_ms: 60_000}
        )

      ref = Process.monitor(pid)
      assert Session.get_state(pid) == :connected

      # Force the internal state to bad_state to trigger a check_connection failure
      # This is done by calling the reconnect path directly via :check_health with bad state.
      # We use :sys.replace_state to simulate the connector returning bad state.
      :sys.replace_state(pid, fn data -> %{data | state: :bad_state} end)

      send(pid, :check_health)

      # Session should reconnect (not stop) because credentials are still valid
      # Give it a moment to process
      Process.sleep(100)

      assert Process.alive?(pid)
      refute_received {:DOWN, ^ref, :process, ^pid, _}

      # After reconnect, state is :connected again
      assert Session.get_state(pid) == :connected
    end

    test "disabling credentials also stops the session via PubSub before reconnect fires" do
      ctx = admin_ctx()
      {:ok, conn} = create_bearer_conn(ctx)

      pid =
        start_supervised!(
          {Session,
           connection: conn,
           connector_module: ReconnectConnector,
           health_check_interval_ms: 60_000}
        )

      ref = Process.monitor(pid)

      # Disable credentials — PubSub broadcast fires immediately and closes the
      # session regardless of its current health-check state.
      {:ok, usage} = Secrets.get_usage_for_slot("connection", conn.id, "credentials")
      :ok = Secrets.disable(ctx, usage.secret_id)

      assert_receive {:DOWN, ^ref, :process, ^pid, :close_session_broadcast}, 2000
    end
  end

  # ── Sessions manager fingerprint ─────────────────────────────────────────────

  describe "credential fingerprint determinism" do
    test "same credentials produce the same fingerprint" do
      creds = %{"auth_type" => "bearer", "token" => "tok-abc"}

      fp1 = :erlang.phash2(creds)
      fp2 = :erlang.phash2(creds)

      assert fp1 == fp2
    end

    test "different credentials produce different fingerprints" do
      creds1 = %{"auth_type" => "bearer", "token" => "tok-abc"}
      creds2 = %{"auth_type" => "bearer", "token" => "tok-xyz"}

      refute :erlang.phash2(creds1) == :erlang.phash2(creds2)
    end

    test "credential rotation changes the payload fingerprint used by Sessions" do
      ctx = admin_ctx()
      {:ok, conn} = create_bearer_conn(ctx)

      # Read the credential payload before rotation — Sessions.cred_fingerprint/1
      # calls :erlang.phash2(connection.credentials) where connection.credentials
      # is the map resolved from Secrets by Gateway.with_credentials.
      {:ok, creds_before, version} = Secrets.resolve_for_use("connection", conn.id, "credentials")
      fp_before = :erlang.phash2(creds_before)

      # Rotate by writing a new token value
      {:ok, _new_version} =
        Secrets.system_replace_for_use(
          "connection",
          conn.id,
          "credentials",
          %{"auth_type" => "bearer", "token" => "rotated-#{System.unique_integer()}"},
          version
        )

      {:ok, creds_after, _} = Secrets.resolve_for_use("connection", conn.id, "credentials")
      fp_after = :erlang.phash2(creds_after)

      refute fp_before == fp_after
    end
  end

  # ── Sessions cache: cached session reuse ─────────────────────────────────────

  describe "Sessions cache: cached session reuse" do
    setup do
      ctx = admin_ctx()
      {:ok, conn} = create_bearer_conn(ctx)

      # Populate connection.credentials by resolving from Secrets —
      # this mimics what Gateway.with_credentials/1 does before calling
      # Sessions.get_or_open. The Sessions fingerprint is based on this field.
      {:ok, creds, _} = Secrets.resolve_for_use("connection", conn.id, "credentials")
      conn_with_creds = %{conn | credentials: creds}

      definition = %{entry_module: TestConnector, health_check_interval_ms: 60_000}

      on_exit(fn -> Sessions.close(conn.id) end)

      %{conn: conn, conn_with_creds: conn_with_creds, ctx: ctx, definition: definition}
    end

    test "consecutive get_or_open calls return the same cached session pid", %{
      conn_with_creds: conn_with_creds,
      definition: definition
    } do
      {:ok, _state} = Sessions.get_or_open(conn_with_creds, definition)

      sessions_state = :sys.get_state(Sessions)
      pid1 = sessions_state.sessions[conn_with_creds.id]
      assert is_pid(pid1)

      {:ok, _state2} = Sessions.get_or_open(conn_with_creds, definition)

      sessions_state2 = :sys.get_state(Sessions)
      pid2 = sessions_state2.sessions[conn_with_creds.id]

      # Second call must reuse the cached session, not start a new process
      assert pid1 == pid2
    end

    test "credential rotation causes stale detection and session replacement", %{
      conn: conn,
      conn_with_creds: conn_with_creds,
      ctx: _ctx,
      definition: definition
    } do
      {:ok, _state} = Sessions.get_or_open(conn_with_creds, definition)

      sessions_state = :sys.get_state(Sessions)
      pid1 = sessions_state.sessions[conn.id]
      assert is_pid(pid1)
      ref = Process.monitor(pid1)

      # Rotate credentials — changes the fingerprint visible to Sessions
      {:ok, _, version} = Secrets.resolve_for_use("connection", conn.id, "credentials")

      {:ok, _} =
        Secrets.system_replace_for_use(
          "connection",
          conn.id,
          "credentials",
          %{"auth_type" => "bearer", "token" => "rotated-#{System.unique_integer()}"},
          version
        )

      {:ok, new_creds, _} = Secrets.resolve_for_use("connection", conn.id, "credentials")
      conn_with_new_creds = %{conn | credentials: new_creds}

      # get_or_open with updated fingerprint triggers stale detection:
      # Sessions closes the old session and opens a fresh one
      {:ok, _state2} = Sessions.get_or_open(conn_with_new_creds, definition)

      # Old session was terminated
      assert_receive {:DOWN, ^ref, :process, ^pid1, _}, 2000

      # New session is running and is a different process
      sessions_state2 = :sys.get_state(Sessions)
      pid2 = sessions_state2.sessions[conn.id]
      assert is_pid(pid2)
      assert pid1 != pid2
    end
  end
end
