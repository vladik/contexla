defmodule Contexla.Platform.Test.Web.Intelligence.ApprovalsLiveTest do
  use Contexla.Platform.Test.Support.ConnCase, async: false

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Contexla.Platform.Identity
  alias Contexla.Platform.Intelligence.{Approvals, Sessions}

  setup %{conn: conn} do
    user = user_fixture()
    ctx = user_context_fixture(user)
    %{conn: log_in_user(conn, user), user: user, ctx: ctx}
  end

  describe "empty state" do
    test "shows no-pending message when no external approvals exist", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/agent?tab=approvals")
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

      {:ok, _view, html} = live(conn, ~p"/agent?tab=approvals")
      assert html =~ "test.op"
    end

    test "links to the conversation for session-linked approvals", %{conn: conn, ctx: ctx} do
      alias Contexla.Platform.Intelligence.Sessions

      {:ok, session} = Sessions.create_session(ctx, %{provider_key: "test", model: "test"})

      {:ok, _req} =
        Approvals.create_request(ctx, %{
          instance_id: Ecto.UUID.generate(),
          operation_id: "session.op",
          input: %{},
          agent_session_id: session.id
        })

      {:ok, _view, html} = live(conn, ~p"/agent?tab=approvals")
      assert html =~ "session.op"
      assert html =~ ~p"/agent/#{session.id}"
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

      {:ok, view, _html} = live(conn, ~p"/agent?tab=approvals")

      assert render(view) =~ "approve.me"

      view
      |> with_target("#agent-approvals")
      |> render_click("approve_external", %{"id" => req.id})

      refute has_element?(view, ~s(button[phx-value-id="#{req.id}"]))
      assert has_element?(view, "#approval-decision-#{req.id}")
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

      {:ok, view, _html} = live(conn, ~p"/agent?tab=approvals")

      assert render(view) =~ "reject.me"

      view
      |> with_target("#agent-approvals")
      |> render_click("reject_external", %{"id" => req.id})

      refute has_element?(view, ~s(button[phx-value-id="#{req.id}"]))
      assert has_element?(view, "#approval-decision-#{req.id}")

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

      {:ok, view, _html} = live(conn, ~p"/agent?tab=approvals")

      view
      |> with_target("#agent-approvals")
      |> render_click("approve_external", %{"id" => req.id})

      assert {:ok, %{status: "pending"}} = Approvals.get_request(ctx, req.id)
    end

    test "sensitive parameters are redacted", %{conn: conn, ctx: ctx} do
      {:ok, _req} =
        Approvals.create_request(ctx, %{
          instance_id: Ecto.UUID.generate(),
          operation_id: "test.op",
          input: %{"password" => "secret123", "name" => "my-resource"}
        })

      {:ok, _view, html} = live(conn, ~p"/agent?tab=approvals")

      assert html =~ "[redacted]"
      refute html =~ "secret123"
      assert html =~ "my-resource"
    end
  end

  test "operator badge counts only its external request and own conversation",
       %{conn: conn, ctx: operator} do
    other = user_context_fixture(admin_fixture())
    {own_external, own_session, _} = approval_pair(operator, "own")
    {foreign_external, foreign_session, foreign_conversation} = approval_pair(other, "foreign")

    {:ok, view, html} = live(conn, ~p"/agent?tab=approvals")
    assert badge?(view, "2")

    assert has_element?(
             view,
             ~s(button[phx-click="approve_external"][phx-value-id="#{own_external.id}"])
           )

    assert has_element?(view, ~s(a[href="/agent/#{own_session.id}"]), "own.conversation")
    refute html =~ foreign_external.operation_id
    refute html =~ foreign_conversation.operation_id
    refute html =~ foreign_session.id
    assert Approvals.count_pending_sessions(operator) == 1
  end

  test "admin sees external requests and its own conversation, then loses cross-user actions on demotion",
       %{conn: conn} do
    admin = user_context_fixture(admin_fixture())
    other = user_context_fixture(user_fixture())
    {own_external, own_session, _} = approval_pair(admin, "own")
    {foreign_external, foreign_session, foreign_conversation} = approval_pair(other, "foreign")
    {resolved_external, _, resolved_conversation} = approval_pair(other, "resolved")
    {:ok, _} = Approvals.reject(other, resolved_external.id)
    {:ok, _} = Approvals.reject(other, resolved_conversation.id)

    {:ok, view, html} = live(log_in_user(conn, admin.user), ~p"/agent?tab=approvals")
    assert badge?(view, "3")

    assert has_element?(
             view,
             ~s(button[phx-click="approve_external"][phx-value-id="#{foreign_external.id}"])
           )

    assert has_element?(view, ~s(a[href="/agent/#{own_session.id}"]), "own.conversation")
    assert html =~ resolved_external.operation_id
    refute html =~ foreign_conversation.operation_id
    refute html =~ resolved_conversation.operation_id
    refute html =~ foreign_session.id
    assert Approvals.count_pending_sessions(admin) == 1

    assert {:ok, _} = Identity.update_user_role(admin.user, :operator)
    :sys.get_state(view.pid)
    assert badge?(view, "2")
    refute render(view) =~ resolved_external.operation_id

    for action <- ["approve_external", "reject_external"] do
      view
      |> with_target("#agent-approvals")
      |> render_click(action, %{"id" => foreign_external.id})
    end

    assert {:ok, %{status: "pending"}} = Approvals.get_request(other, foreign_external.id)

    assert has_element?(
             view,
             ~s(button[phx-click="approve_external"][phx-value-id="#{own_external.id}"])
           )
  end

  test "legacy approvals path redirects to the Agent tab", %{conn: conn} do
    assert {:error, {_, %{to: "/agent?tab=approvals"}}} = live(conn, ~p"/approvals")
  end

  describe "unauthenticated" do
    test "redirects to login", %{conn: _conn} do
      assert {:error, {:redirect, %{to: "/users/log-in"}}} =
               live(build_conn(), ~p"/agent?tab=approvals")
    end
  end

  defp badge?(view, count) do
    has_element?(view, ~s(#agent-tabs a[href="/agent?tab=approvals"] span), count)
  end

  defp approval_pair(ctx, label) do
    {:ok, session} = Sessions.create_session(ctx, %{provider_key: "test", model: "test"})
    attrs = %{instance_id: Ecto.UUID.generate(), input: %{}}

    {:ok, external} =
      Approvals.create_request(ctx, Map.put(attrs, :operation_id, label <> ".external"))

    {:ok, conversation} =
      Approvals.create_request(
        ctx,
        Map.merge(attrs, %{
          operation_id: label <> ".conversation",
          agent_session_id: session.id
        })
      )

    {external, session, conversation}
  end
end
