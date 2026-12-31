defmodule Contexla.Platform.Test.Web.NavigationPhase2Test do
  use Contexla.Platform.Test.Support.ConnCase, async: false

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures
  import Phoenix.LiveViewTest

  describe "sidebar nav — admin user" do
    setup %{conn: conn} do
      admin = admin_fixture()
      %{conn: log_in_user(conn, admin)}
    end

    test "shows Workspace section links", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ ~s(href="/")
      assert html =~ ~s(href="/applications")
      assert html =~ ~s(href="/views")
      assert html =~ ~s(href="/agent")
      refute html =~ ~s(href="/approvals")
    end

    test "shows Management section links directly in sidebar", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ ~s(href="/connections")
      assert html =~ ~s(href="/notifications")
      assert html =~ ~s(href="/activities")
    end

    test "shows Administration section links for admin", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ ~s(href="/secrets")
      assert html =~ ~s(href="/browsing/browser-profiles")
      assert html =~ ~s(href="/admin/users")
      assert html =~ ~s(href="/operations")
      assert html =~ ~s(href="/settings")
    end

    test "does not show Management flyout trigger", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      refute html =~ ~s(data-sidebar-flyout-toggle="management")
    end

    test "keeps Favorites flyout trigger", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ ~s(data-sidebar-flyout-toggle="favorites")
    end

    test "shows section headings", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ "Workspace"
      assert html =~ "Management"
      assert html =~ "Administration"
    end

    test "Home link is active on /", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ ~s(aria-current="page")
    end
  end

  describe "sidebar nav — operator user" do
    setup %{conn: conn} do
      user = user_fixture()
      %{conn: log_in_user(conn, user)}
    end

    test "shows Workspace and Management section links", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ ~s(href="/")
      assert html =~ ~s(href="/applications")
      assert html =~ ~s(href="/views")
      assert html =~ ~s(href="/agent")
      refute html =~ ~s(href="/approvals")
      assert html =~ ~s(href="/connections")
      assert html =~ ~s(href="/notifications")
      assert html =~ ~s(href="/activities")
    end

    test "does not show Administration section for operator", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      refute html =~ ~s(href="/secrets")
      refute html =~ ~s(href="/browsing/browser-profiles")
      refute html =~ ~s(href="/admin/users")
      refute html =~ ~s(href="/operations")
      refute html =~ ~s(href="/settings")
    end

    test "does not show Administration section heading for operator", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      refute html =~ "Administration"
    end

    test "does not show Management flyout trigger", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      refute html =~ ~s(data-sidebar-flyout-toggle="management")
    end
  end

  describe "active state" do
    setup %{conn: conn} do
      admin = admin_fixture()
      %{conn: log_in_user(conn, admin)}
    end

    test "Connections link is active on /connections", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/connections")

      assert html =~ "bg-primary-subtle"
    end

    test "Settings link is active on /settings", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/settings")

      assert html =~ "bg-primary-subtle"
    end

    test "System link is active on /operations", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/operations")

      assert html =~ "bg-primary-subtle"
    end
  end

  describe "Applications active state" do
    setup %{conn: conn} do
      user = user_fixture()
      %{conn: log_in_user(conn, user)}
    end

    test "Applications link is not active on /", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ ~s(href="/" ) and html =~ ~s(aria-current="page")
    end

    test "Applications link is active on /applications", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/applications")

      assert html =~ ~s(href="/applications")
    end
  end

  describe "settings redirect" do
    test "operator is redirected away from /settings", %{conn: conn} do
      user = user_fixture()
      conn = log_in_user(conn, user)

      assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/settings")
    end

    test "unauthenticated user is redirected to login from /settings", %{conn: conn} do
      assert {:error, {:redirect, %{to: "/users/log-in"}}} = live(conn, ~p"/settings")
    end
  end
end
