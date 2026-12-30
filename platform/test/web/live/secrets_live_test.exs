defmodule Contexla.Platform.Test.Test.Web.Secrets.SecretsLiveTest do
  use Contexla.Platform.Test.Support.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Platform.Secrets

  setup %{conn: conn} do
    admin = admin_fixture()
    %{conn: log_in_user(conn, admin), ctx: user_context_fixture(admin)}
  end

  describe "index" do
    test "renders empty state", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/secrets")
      assert html =~ "Secrets"
      assert html =~ "No secrets yet"
    end

    test "lists existing secrets", %{conn: conn, ctx: ctx} do
      {:ok, _} = Secrets.create(ctx, %{"name" => "listed-secret"}, %{"token" => "abc"})
      {:ok, _lv, html} = live(conn, ~p"/secrets")
      assert html =~ "listed-secret"
    end
  end

  describe "create" do
    test "creates a secret and redirects to index", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/secrets/new")

      assert {:error, {:live_redirect, %{to: "/secrets"}}} =
               lv
               |> form("form[phx-submit='create']", %{
                 "secret" => %{
                   "name" => "new-cred",
                   "value_json" => ~s({"username": "user1", "password": "pass1"})
                 }
               })
               |> render_submit()
    end

    test "shows validation error for missing name", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/secrets/new")

      result =
        lv
        |> form("form[phx-submit='create']", %{
          "secret" => %{
            "name" => "",
            "value_json" => "{}"
          }
        })
        |> render_submit()

      assert result =~ "can&#39;t be blank"
    end
  end

  describe "edit" do
    setup %{ctx: ctx} do
      {:ok, meta} = Secrets.create(ctx, %{"name" => "edit-test"}, %{"v" => 1})
      %{secret: meta}
    end

    test "renders secret detail", %{conn: conn, secret: secret} do
      {:ok, _lv, html} = live(conn, ~p"/secrets/#{secret.id}/edit")
      assert html =~ "edit-test"
      assert html =~ "Rotate value"
    end

    test "rotate redirects back to edit page", %{conn: conn, secret: secret} do
      {:ok, lv, _html} = live(conn, ~p"/secrets/#{secret.id}/edit")

      assert {:error, {:live_redirect, %{to: path}}} =
               lv
               |> form("form[phx-submit='rotate']", %{
                 "rotate" => %{
                   "version" => "1",
                   "value_json" => ~s({"v": 2})
                 }
               })
               |> render_submit()

      assert path == ~p"/secrets/#{secret.id}/edit"
    end

    test "disable redirects to index", %{conn: conn, secret: secret} do
      {:ok, lv, _html} = live(conn, ~p"/secrets/#{secret.id}/edit")

      assert {:error, {:live_redirect, %{to: "/secrets"}}} =
               lv
               |> element("button[phx-click='disable']")
               |> render_click(%{"id" => secret.id})
    end
  end
end
