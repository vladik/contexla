defmodule Contexla.Platform.Test.Test.Web.OperationsLiveTest do
  use Contexla.Platform.Test.Support.ConnCase, async: false

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures
  import Phoenix.LiveViewTest

  test "renders installation operations for an administrator", %{conn: conn} do
    conn = log_in_user(conn, admin_fixture())

    {:ok, view, html} = live(conn, ~p"/operations")

    assert html =~ "Platform health, runtime packages, job recovery and audit"
    assert has_element?(view, "#system-header")
    assert html =~ "System checks"
    assert html =~ "Background Jobs"
    assert has_element?(view, ~s(a[href="/operations/support-bundle"]), "Support bundle")
  end

  test "redirects a regular user", %{conn: conn} do
    conn = log_in_user(conn, user_fixture())

    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/operations")
  end
end
