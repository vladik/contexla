defmodule Contexla.Platform.Test.Web.Intelligence.ApprovalsLiveTest do
  use Contexla.Platform.Test.Support.ConnCase, async: false

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Contexla.Platform.Intelligence.Approvals

  setup %{conn: conn} do
    user = user_fixture()
    ctx = user_context_fixture(user)
    %{conn: log_in_user(conn, user), user: user, ctx: ctx}
  end

  describe "empty state" do
    test "shows no-pending message when no external approvals exist", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/approvals")
      assert html =~ "No pending external approvals"
    end
  end

  describe "external approval list" do
    test "shows external (non-session) pending approvals", %{conn: conn, ctx: ctx} do
      {:ok, _req} =
        Approvals.create_request(ctx, %{
          instance_id: Ecto.UUID.generate(),
          operation_id: "test.op",
          input: %{}
        })

      {:ok, _view, html} = live(conn, ~p"/approvals")
      assert html =~ "test.op"
    end

    test "does not show session-linked approvals", %{conn: conn, ctx: ctx} do
      alias Contexla.Platform.Intelligence.Sessions

      {:ok, session} = Sessions.create_session(ctx, %{provider_key: "test", model: "test"})

      {:ok, _req} =
        Approvals.create_request(ctx, %{
          instance_id: Ecto.UUID.generate(),
          operation_id: "session.op",
          input: %{},
          agent_session_id: session.id
        })

      {:ok, _view, html} = live(conn, ~p"/approvals")
      refute html =~ "session.op"
    end

    test "approve_external resolves the request and removes it from the list", %{
      conn: conn,
      ctx: ctx
    } do
      {:ok, req} =
        Approvals.create_request(ctx, %{
          instance_id: Ecto.UUID.generate(),
          operation_id: "approve.me",
          input: %{}
        })

      {:ok, view, _html} = live(conn, ~p"/approvals")

      assert render(view) =~ "approve.me"

      render_click(view, "approve_external", %{"id" => req.id})

      refute render(view) =~ "approve.me"
    end

    test "reject_external resolves the request and removes it from the list", %{
      conn: conn,
      ctx: ctx
    } do
      {:ok, req} =
        Approvals.create_request(ctx, %{
          instance_id: Ecto.UUID.generate(),
          operation_id: "reject.me",
          input: %{}
        })

      {:ok, view, _html} = live(conn, ~p"/approvals")

      assert render(view) =~ "reject.me"

      render_click(view, "reject_external", %{"id" => req.id})

      refute render(view) =~ "reject.me"

      {:ok, resolved} = Approvals.get_request(ctx, req.id)
      assert resolved.status == "rejected"
    end

    test "approve_external is blocked for session-linked approvals", %{conn: conn, ctx: ctx} do
      alias Contexla.Platform.Intelligence.Sessions

      {:ok, session} = Sessions.create_session(ctx, %{provider_key: "test", model: "test"})

      {:ok, req} =
        Approvals.create_request(ctx, %{
          instance_id: Ecto.UUID.generate(),
          operation_id: "session.only",
          input: %{},
          agent_session_id: session.id
        })

      {:ok, view, _html} = live(conn, ~p"/approvals")

      html = render_click(view, "approve_external", %{"id" => req.id})
      assert html =~ "Agent conversation"
    end

    test "sensitive parameters are redacted", %{conn: conn, ctx: ctx} do
      {:ok, _req} =
        Approvals.create_request(ctx, %{
          instance_id: Ecto.UUID.generate(),
          operation_id: "test.op",
          input: %{"password" => "secret123", "name" => "my-resource"}
        })

      {:ok, _view, html} = live(conn, ~p"/approvals")

      assert html =~ "[redacted]"
      refute html =~ "secret123"
      assert html =~ "my-resource"
    end
  end

  describe "unauthenticated" do
    test "redirects to login", %{conn: _conn} do
      assert {:error, {:redirect, %{to: "/users/log-in"}}} =
               live(build_conn(), ~p"/approvals")
    end
  end
end
