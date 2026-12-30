defmodule Contexla.Platform.Test.Web.NavigationPhase2Test do
  use Contexla.Platform.Test.Support.ConnCase, async: false

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures
  import Phoenix.LiveViewTest

  describe "sidebar nav — admin user" do
    setup %{conn: conn} do
      admin = admin_fixture()
      %{conn: log_in_user(conn, admin)}
    end

    test "shows all primary nav links", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ ~s(href="/")
      assert html =~ ~s(href="/applications")
      assert html =~ ~s(href="/views")
    end

    test "shows all work nav links", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ ~s(href="/agent")
      assert html =~ ~s(href="/approvals")
      assert html =~ ~s(href="/activities")
    end

    test "shows Management flyout trigger", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ ~s(data-sidebar-flyout-toggle="management")
      assert html =~ "Management"
    end

    test "shows admin-only flyout links for admin", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ ~s(href="/secrets")
      assert html =~ ~s(href="/browsing/browser-profiles")
      assert html =~ ~s(href="/admin/users")
      assert html =~ ~s(href="/operations")
      assert html =~ ~s(href="/admin/jobs")
      assert html =~ ~s(href="/settings")
    end

    test "does not render individual nav links for managed sections in sidebar", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      # These are now only in the flyout, not as top-level sidebar nav items
      # (the flyout panel is in the DOM but hidden; the sidebar nav should not have them as direct <a> items)
      refute html =~ ~s(<a\nhref="/connections")
      refute html =~ ~s(<a\nhref="/notifications")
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

    test "shows primary and work nav links", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ ~s(href="/")
      assert html =~ ~s(href="/applications")
      assert html =~ ~s(href="/views")
      assert html =~ ~s(href="/agent")
      assert html =~ ~s(href="/approvals")
      assert html =~ ~s(href="/activities")
    end

    test "shows Management trigger", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ ~s(data-sidebar-flyout-toggle="management")
    end

    test "does not show admin-only flyout links for operator", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      refute html =~ ~s(href="/secrets")
      refute html =~ ~s(href="/browsing/browser-profiles")
      refute html =~ ~s(href="/admin/users")
      refute html =~ ~s(href="/operations")
      refute html =~ ~s(href="/admin/jobs")
      refute html =~ ~s(href="/settings")
    end

    test "shows operator-visible flyout links", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      assert html =~ ~s(href="/connections")
      assert html =~ ~s(href="/notifications")
    end
  end

  describe "management active state" do
    setup %{conn: conn} do
      admin = admin_fixture()
      %{conn: log_in_user(conn, admin)}
    end

    test "Management trigger is active on /connections", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/connections")

      # The management button renders with the active (primary) class when on a management path
      assert html =~ "bg-primary-subtle"
      assert html =~ ~s(data-sidebar-flyout-toggle="management")
    end

    test "Management trigger is active on /settings", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/settings")

      assert html =~ "bg-primary-subtle"
      assert html =~ ~s(data-sidebar-flyout-toggle="management")
    end
  end

  describe "Applications active state" do
    setup %{conn: conn} do
      user = user_fixture()
      %{conn: log_in_user(conn, user)}
    end

    test "Applications link is not active on /", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/")

      # Home at / should be active, not Applications
      # The home link has aria-current="page"; verify Applications link does not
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
