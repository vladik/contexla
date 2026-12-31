defmodule Contexla.Platform.Test.Web.HomeLiveTest do
  use Contexla.Platform.Test.Support.ConnCase, async: false

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Contexla.Platform.{Repo, Intelligence.Approvals, Intelligence.Sessions}

  describe "admin user" do
    setup %{conn: conn} do
      admin = admin_fixture()
      %{conn: log_in_user(conn, admin), admin: admin}
    end

    test "renders Home sections", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ "Needs attention"
      assert html =~ "Operation activity"
      assert html =~ "Recent operations"
      assert html =~ "Applications"
    end

    test "renders neutral attention state when no items need attention", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ "No items need your attention"
    end

    test "shows pending approval count and link when approvals exist", %{
      conn: conn,
      admin: admin
    } do
      instance_id = Ecto.UUID.generate()
      admin_ctx = Contexla.Platform.Identity.UserContext.for_user(admin)

      {:ok, session} =
        Sessions.create_session(admin_ctx, %{provider_key: "test", model: "test"})

      {:ok, _} =
        Approvals.create_request(admin_ctx, %{
          instance_id: instance_id,
          operation_id: "test.op",
          input: %{},
          agent_session_id: session.id
        })

      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ "1 pending approval"
      assert html =~ "Review approvals"
      assert html =~ ~s(href="/agent")
    end

    test "shows failed job count and discarded-tab link when discarded jobs exist", %{conn: conn} do
      Repo.insert!(%Oban.Job{
        worker: "Contexla.TestWorker",
        queue: "test",
        args: %{},
        state: "discarded",
        max_attempts: 3,
        scheduled_at: DateTime.utc_now()
      })

      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ "failed background job"
      assert html =~ "Open job queue"
      assert html =~ ~s(href="/admin/jobs?tab=discarded")
    end

    test "does not show failed job count for retryable jobs", %{conn: conn} do
      Repo.insert!(%Oban.Job{
        worker: "Contexla.TestWorker",
        queue: "test",
        args: %{},
        state: "retryable",
        max_attempts: 3,
        scheduled_at: DateTime.utc_now()
      })

      {:ok, _view, html} = live(conn, ~p"/")

      refute html =~ "failed background job"
    end

    test "shows operation activity section", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ "Running"
      assert html =~ "Completed (24h)"
      assert html =~ "Failed (24h)"
    end

    test "shows empty recent operations state", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ "No operation runs recorded yet"
    end

    test "shows empty applications state with create link", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ "No Application Instances configured yet"
      assert html =~ ~s(href="/applications/new")
    end
  end

  describe "operator user" do
    setup %{conn: conn} do
      user = user_fixture()
      %{conn: log_in_user(conn, user), user: user}
    end

    test "renders Home for an operator", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ "Needs attention"
      assert html =~ "Operation activity"
    end

    test "shows pending approval count for operator", %{conn: conn, user: user} do
      instance_id = Ecto.UUID.generate()
      user_ctx = Contexla.Platform.Identity.UserContext.for_user(user)

      {:ok, session} =
        Sessions.create_session(user_ctx, %{provider_key: "test", model: "test"})

      {:ok, _} =
        Approvals.create_request(user_ctx, %{
          instance_id: instance_id,
          operation_id: "test.op",
          input: %{},
          agent_session_id: session.id
        })

      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ "1 pending approval"
    end

    test "does not show failed job count or link to job queue for operator", %{conn: conn} do
      Repo.insert!(%Oban.Job{
        worker: "Contexla.TestWorker",
        queue: "test",
        args: %{},
        state: "discarded",
        max_attempts: 3,
        scheduled_at: DateTime.utc_now()
      })

      {:ok, _view, html} = live(conn, ~p"/")

      refute html =~ "failed background job"
      refute html =~ ~s(href="/admin/jobs)
    end
  end

  describe "unauthenticated" do
    test "redirects to login", %{conn: conn} do
      assert {:error, {:redirect, %{to: "/users/log-in"}}} = live(conn, ~p"/")
    end
  end

  describe "navigation" do
    test "logo link points to / in desktop sidebar", %{conn: conn} do
      admin = admin_fixture()
      conn = log_in_user(conn, admin)
      {:ok, _view, html} = live(conn, ~p"/applications")

      assert html =~ ~s(href="/")
    end
  end
end
