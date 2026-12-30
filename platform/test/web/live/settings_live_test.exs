defmodule Contexla.Platform.Test.Web.SettingsLiveTest do
  use Contexla.Platform.Test.Support.ConnCase, async: false

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures
  import Phoenix.LiveViewTest

  describe "admin access" do
    setup %{conn: conn} do
      admin = admin_fixture()
      %{conn: log_in_user(conn, admin)}
    end

    test "renders settings page", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/settings")

      assert html =~ "Settings"
      assert html =~ "Data retention"
      assert html =~ "Outbound email"
      assert html =~ "Security"
    end

    test "does not render raw encryption key value", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/settings")

      # Key source info is shown, but the raw key bytes are never rendered
      assert html =~ "Encryption key"
      assert html =~ "Key source"
      # The actual base64 key must never appear — it would be a 44-char base64 string
      # ending in = from Application.get_env(:contexla, :encryption_key)
      key = Application.get_env(:contexla, :encryption_key)
      refute html =~ key
    end

    test "renders key source information", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/settings")

      # One of these source descriptions must appear
      assert html =~ "Environment variable" or html =~ "Application config" or html =~ "File:"
    end
  end

  describe "operator access" do
    setup %{conn: conn} do
      user = user_fixture()
      %{conn: log_in_user(conn, user)}
    end

    test "redirects operator away from /settings", %{conn: conn} do
      assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/settings")
    end
  end

  describe "unauthenticated" do
    test "redirects to login", %{conn: conn} do
      assert {:error, {:redirect, %{to: "/users/log-in"}}} = live(conn, ~p"/settings")
    end
  end
end
