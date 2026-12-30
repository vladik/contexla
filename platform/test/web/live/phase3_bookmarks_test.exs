defmodule Contexla.Platform.Web.Phase3BookmarksTest do
  use Contexla.Platform.Test.Support.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Platform.Identity

  # ---------------------------------------------------------------------------
  # Persistence layer
  # ---------------------------------------------------------------------------

  describe "Identity.Bookmarks persistence" do
    test "add stores a bookmark for the user" do
      user = user_fixture()
      assert {:ok, bm} = Identity.add_bookmark(user.id, "/connections", "Connections")
      assert bm.url == "/connections"
      assert bm.name == "Connections"
    end

    test "add rejects non-relative URLs" do
      user = user_fixture()

      assert {:error, %Ecto.Changeset{errors: errors}} =
               Identity.add_bookmark(user.id, "https://example.com", "Bad")

      assert Keyword.has_key?(errors, :url)
    end

    test "add rejects names exceeding 100 characters" do
      user = user_fixture()
      long_name = String.duplicate("x", 101)

      assert {:error, %Ecto.Changeset{errors: errors}} =
               Identity.add_bookmark(user.id, "/connections", long_name)

      assert Keyword.has_key?(errors, :name)
    end

    test "add prevents duplicate URLs per user" do
      user = user_fixture()
      assert {:ok, _} = Identity.add_bookmark(user.id, "/connections", "First")
      assert {:error, _} = Identity.add_bookmark(user.id, "/connections", "Duplicate")
    end

    test "list returns bookmarks ordered by position then insertion time" do
      user = user_fixture()
      {:ok, _} = Identity.add_bookmark(user.id, "/connections", "Connections")
      {:ok, _} = Identity.add_bookmark(user.id, "/notifications", "Notifications")
      {:ok, _} = Identity.add_bookmark(user.id, "/agent", "Agent")

      names = user.id |> Identity.list_bookmarks() |> Enum.map(& &1.name)
      assert names == ["Connections", "Notifications", "Agent"]
    end

    test "remove deletes the bookmark" do
      user = user_fixture()
      {:ok, bm} = Identity.add_bookmark(user.id, "/connections", "Connections")
      assert {:ok, _} = Identity.remove_bookmark(user.id, bm.id)
      assert Identity.list_bookmarks(user.id) == []
    end

    test "remove returns not_found for unknown id" do
      user = user_fixture()
      assert {:error, :not_found} = Identity.remove_bookmark(user.id, Ecto.UUID.generate())
    end

    test "rename updates the bookmark name" do
      user = user_fixture()
      {:ok, bm} = Identity.add_bookmark(user.id, "/connections", "Old Name")
      assert {:ok, updated} = Identity.rename_bookmark(user.id, bm.id, "New Name")
      assert updated.name == "New Name"
    end

    test "rename rejects empty names" do
      user = user_fixture()
      {:ok, bm} = Identity.add_bookmark(user.id, "/connections", "Name")
      assert {:error, %Ecto.Changeset{}} = Identity.rename_bookmark(user.id, bm.id, "")
    end

    test "move_up swaps bookmark with predecessor" do
      user = user_fixture()
      {:ok, _} = Identity.add_bookmark(user.id, "/a", "A")
      {:ok, bm_b} = Identity.add_bookmark(user.id, "/b", "B")

      Identity.move_bookmark_up(user.id, bm_b.id)

      names = user.id |> Identity.list_bookmarks() |> Enum.map(& &1.name)
      assert names == ["B", "A"]
    end

    test "move_down swaps bookmark with successor" do
      user = user_fixture()
      {:ok, bm_a} = Identity.add_bookmark(user.id, "/a", "A")
      {:ok, _} = Identity.add_bookmark(user.id, "/b", "B")

      Identity.move_bookmark_down(user.id, bm_a.id)

      names = user.id |> Identity.list_bookmarks() |> Enum.map(& &1.name)
      assert names == ["B", "A"]
    end

    test "reorder sets explicit positions" do
      user = user_fixture()
      {:ok, bm_a} = Identity.add_bookmark(user.id, "/a", "A")
      {:ok, bm_b} = Identity.add_bookmark(user.id, "/b", "B")
      {:ok, bm_c} = Identity.add_bookmark(user.id, "/c", "C")

      Identity.reorder_bookmarks(user.id, [bm_c.id, bm_a.id, bm_b.id])

      names = user.id |> Identity.list_bookmarks() |> Enum.map(& &1.name)
      assert names == ["C", "A", "B"]
    end
  end

  # ---------------------------------------------------------------------------
  # Authorization — bookmarks are user-scoped
  # ---------------------------------------------------------------------------

  describe "bookmark authorization" do
    test "find_bookmark returns nil for another user's bookmark URL" do
      owner = user_fixture()
      other = user_fixture()
      {:ok, _} = Identity.add_bookmark(owner.id, "/connections", "Mine")

      assert Identity.find_bookmark(other.id, "/connections") == nil
    end

    test "remove_bookmark denies cross-user deletion" do
      owner = user_fixture()
      other = user_fixture()
      {:ok, bm} = Identity.add_bookmark(owner.id, "/connections", "Mine")

      assert {:error, :not_found} = Identity.remove_bookmark(other.id, bm.id)
      assert Identity.list_bookmarks(owner.id) != []
    end

    test "rename_bookmark denies cross-user rename" do
      owner = user_fixture()
      other = user_fixture()
      {:ok, bm} = Identity.add_bookmark(owner.id, "/connections", "Original")

      assert {:error, :not_found} = Identity.rename_bookmark(other.id, bm.id, "Hacked")
      [still] = Identity.list_bookmarks(owner.id)
      assert still.name == "Original"
    end
  end

  # ---------------------------------------------------------------------------
  # Navigation — bookmark button visibility in topbar (HTML presence)
  # ---------------------------------------------------------------------------

  describe "bookmark button in topbar" do
    test "shows star button on bookmarkable paths", %{conn: conn} do
      user = user_fixture()
      {:ok, _lv, html} = live(conn |> log_in_user(user), ~p"/connections")

      assert html =~ "hero-star"
      assert html =~ "Add to favorites"
    end

    test "does not show star button on /users/* paths", %{conn: conn} do
      user = user_fixture()
      {:ok, _lv, html} = live(conn |> log_in_user(user), ~p"/users/settings")

      refute html =~ "Add to favorites"
    end

    test "star is filled when path is already bookmarked", %{conn: conn} do
      user = user_fixture()
      {:ok, _} = Identity.add_bookmark(user.id, "/connections", "Connections")
      {:ok, _lv, html} = live(conn |> log_in_user(user), ~p"/connections")

      assert html =~ "Remove bookmark"
      assert html =~ "hero-star-solid"
    end

    test "star button renders popup anchor when not bookmarked", %{conn: conn} do
      user = user_fixture()
      {:ok, _lv, html} = live(conn |> log_in_user(user), ~p"/connections")

      assert html =~ ~s(phx-click="show_bookmark_popup")
    end

    test "star button renders remove event when already bookmarked", %{conn: conn} do
      user = user_fixture()
      {:ok, bm} = Identity.add_bookmark(user.id, "/connections", "Connections")
      {:ok, _lv, html} = live(conn |> log_in_user(user), ~p"/connections")

      assert html =~ ~s(phx-click="remove_bookmark")
      assert html =~ bm.id
    end
  end

  # ---------------------------------------------------------------------------
  # Favorites flyout in sidebar (HTML presence)
  # ---------------------------------------------------------------------------

  describe "favorites flyout" do
    test "shows empty state message when no bookmarks", %{conn: conn} do
      user = user_fixture()
      {:ok, _lv, html} = live(conn |> log_in_user(user), ~p"/")

      assert html =~ "No favorites yet"
      assert html =~ ~s(data-sidebar-flyout="favorites")
    end

    test "shows search input and bookmark links when bookmarks exist", %{conn: conn} do
      user = user_fixture()
      {:ok, _} = Identity.add_bookmark(user.id, "/connections", "My Connections")
      {:ok, _lv, html} = live(conn |> log_in_user(user), ~p"/")

      assert html =~ "My Connections"
      assert html =~ "data-favorites-search"
      assert html =~ ~s(data-favorite-name="My Connections")
    end

    test "active bookmark link is highlighted on matching path", %{conn: conn} do
      user = user_fixture()
      {:ok, _} = Identity.add_bookmark(user.id, "/connections", "Connections")
      {:ok, _lv, html} = live(conn |> log_in_user(user), ~p"/connections")

      assert html =~ "text-primary"
    end

    test "shows rename and remove controls per bookmark", %{conn: conn} do
      user = user_fixture()
      {:ok, bm} = Identity.add_bookmark(user.id, "/connections", "Connections")
      {:ok, _lv, html} = live(conn |> log_in_user(user), ~p"/")

      assert html =~ ~s(phx-click="remove_bookmark")
      assert html =~ ~s(phx-click="rename_bookmark") or html =~ ~s(phx-submit="rename_bookmark")
      assert html =~ bm.id
    end

    test "shows move up/down controls for reordering", %{conn: conn} do
      user = user_fixture()
      {:ok, _} = Identity.add_bookmark(user.id, "/connections", "Connections")
      {:ok, bm_b} = Identity.add_bookmark(user.id, "/notifications", "Notifications")
      {:ok, _lv, html} = live(conn |> log_in_user(user), ~p"/")

      assert html =~ ~s(phx-click="move_bookmark_up")
      assert html =~ ~s(phx-click="move_bookmark_down")
      assert html =~ bm_b.id
    end
  end

  # ---------------------------------------------------------------------------
  # Sidebar cleanup — New Instance shortcut removed
  # ---------------------------------------------------------------------------

  describe "sidebar cleanup" do
    test "sidebar no longer shows New Instance shortcut", %{conn: conn} do
      user = user_fixture()
      {:ok, _lv, html} = live(conn |> log_in_user(user), ~p"/")

      refute html =~ "New Instance"
    end

    test "sidebar shows Favorites trigger and Applications link", %{conn: conn} do
      user = user_fixture()
      {:ok, _lv, html} = live(conn |> log_in_user(user), ~p"/")

      assert html =~ ~s(data-sidebar-flyout-toggle="favorites")
      assert html =~ ~s(href="/applications")
    end
  end

  # ---------------------------------------------------------------------------
  # BookmarkPolicy allowlist — Finding 1 and Finding 6
  # ---------------------------------------------------------------------------

  describe "BookmarkPolicy allowlist" do
    alias Contexla.Platform.Web.BookmarkPolicy

    test "home / is bookmarkable" do
      assert BookmarkPolicy.bookmarkable?("/")
    end

    test "platform management paths are bookmarkable" do
      assert BookmarkPolicy.bookmarkable?("/connections")
      assert BookmarkPolicy.bookmarkable?("/agent")
      assert BookmarkPolicy.bookmarkable?("/views")
      assert BookmarkPolicy.bookmarkable?("/notifications")
      assert BookmarkPolicy.bookmarkable?("/approvals")
      assert BookmarkPolicy.bookmarkable?("/activities")
      assert BookmarkPolicy.bookmarkable?("/applications")
    end

    test "admin management paths are bookmarkable" do
      assert BookmarkPolicy.bookmarkable?("/operations")
      assert BookmarkPolicy.bookmarkable?("/secrets")
      assert BookmarkPolicy.bookmarkable?("/admin")
      assert BookmarkPolicy.bookmarkable?("/settings")
    end

    test "edit paths are bookmarkable — management screens not transient forms" do
      assert BookmarkPolicy.bookmarkable?("/connections/some-id/edit")
      assert BookmarkPolicy.bookmarkable?("/secrets/some-id/edit")
      assert BookmarkPolicy.bookmarkable?("/applications/some-id/settings")
    end

    test "/views/:id/edit is bookmarkable — views management screen (Finding 6)" do
      assert BookmarkPolicy.bookmarkable?("/views/some-view-id/edit")
    end

    test "creation forms are not bookmarkable" do
      refute BookmarkPolicy.bookmarkable?("/connections/new")
      refute BookmarkPolicy.bookmarkable?("/views/new")
      refute BookmarkPolicy.bookmarkable?("/secrets/new")
      refute BookmarkPolicy.bookmarkable?("/notifications/new")
    end

    test "new instance setup surfaces are not bookmarkable" do
      refute BookmarkPolicy.bookmarkable?("/applications/new/some-app/setup")
    end

    test "preview paths are not bookmarkable" do
      refute BookmarkPolicy.bookmarkable?("/views/some-id/preview")
    end

    test "audience view paths are not bookmarkable" do
      refute BookmarkPolicy.bookmarkable?("/v/some-slug")
    end

    test "unknown paths outside allowlist are not bookmarkable" do
      refute BookmarkPolicy.bookmarkable?("/users/settings")
      refute BookmarkPolicy.bookmarkable?("/random")
    end
  end

  # ---------------------------------------------------------------------------
  # BookmarkPolicy URL validation — Finding 2
  # ---------------------------------------------------------------------------

  describe "BookmarkPolicy URL validation" do
    alias Contexla.Platform.Web.BookmarkPolicy

    test "valid relative path is accepted" do
      assert {:ok, "/connections"} = BookmarkPolicy.validate_and_normalize("/connections")
    end

    test "external URL is rejected" do
      assert {:error, :external_url} =
               BookmarkPolicy.validate_and_normalize("https://evil.com/connections")
    end

    test "protocol-relative URL is rejected" do
      assert {:error, :external_url} =
               BookmarkPolicy.validate_and_normalize("//evil.com/connections")
    end

    test "path traversal is rejected" do
      assert {:error, :path_traversal} =
               BookmarkPolicy.validate_and_normalize("/connections/../secrets")
    end

    test "non-bookmarkable path is rejected" do
      assert {:error, :not_bookmarkable} =
               BookmarkPolicy.validate_and_normalize("/connections/new")

      assert {:error, :not_bookmarkable} =
               BookmarkPolicy.validate_and_normalize("/v/audience-slug")
    end
  end

  # ---------------------------------------------------------------------------
  # BookmarkPolicy query parameter allowlist — Finding 3
  # ---------------------------------------------------------------------------

  describe "BookmarkPolicy query parameter allowlist" do
    alias Contexla.Platform.Web.BookmarkPolicy

    test "monitor_id query param is preserved in normalized URL" do
      assert {:ok, url} =
               BookmarkPolicy.validate_and_normalize("/connections?monitor_id=abc123")

      assert url =~ "monitor_id=abc123"
    end

    test "run_id and tab query params are preserved" do
      assert {:ok, url} =
               BookmarkPolicy.validate_and_normalize("/connections?run_id=xyz&tab=logs")

      assert url =~ "run_id=xyz"
      assert url =~ "tab=logs"
    end

    test "unknown query params are stripped from stored URL" do
      assert {:ok, url} =
               BookmarkPolicy.validate_and_normalize(
                 "/connections?monitor_id=abc&foo=bar&baz=qux"
               )

      assert url =~ "monitor_id=abc"
      refute url =~ "foo=bar"
      refute url =~ "baz=qux"
    end

    test "filter_url strips disallowed params from full URL" do
      url = BookmarkPolicy.filter_url("http://localhost/connections?monitor_id=abc&foo=bar")
      assert url == "/connections?monitor_id=abc"
    end

    test "filter_url returns path only when no allowed params remain" do
      url = BookmarkPolicy.filter_url("http://localhost/connections?foo=bar")
      assert url == "/connections"
    end
  end

  # ---------------------------------------------------------------------------
  # Role-based bookmark visibility — Finding 5
  # ---------------------------------------------------------------------------

  describe "role-based bookmark visibility" do
    test "admin user sees admin-path bookmarks in favorites flyout", %{conn: conn} do
      admin = admin_fixture()
      {:ok, _bm} = Identity.add_bookmark(admin.id, "/secrets", "My Secrets")
      {:ok, _lv, html} = live(conn |> log_in_user(admin), ~p"/")
      assert html =~ "My Secrets"
    end

    test "operator user does not see admin-path bookmarks in favorites flyout", %{conn: conn} do
      user = user_fixture()
      {:ok, _bm} = Identity.add_bookmark(user.id, "/secrets", "My Secrets")
      {:ok, _lv, html} = live(conn |> log_in_user(user), ~p"/")
      refute html =~ "My Secrets"
    end

    test "operator user sees non-admin bookmarks in favorites flyout", %{conn: conn} do
      user = user_fixture()
      {:ok, _bm} = Identity.add_bookmark(user.id, "/connections", "My Connections")
      {:ok, _lv, html} = live(conn |> log_in_user(user), ~p"/")
      assert html =~ "My Connections"
    end
  end

  # ---------------------------------------------------------------------------
  # add_bookmark event server-side URL validation — Finding 2 integration
  # ---------------------------------------------------------------------------

  describe "add_bookmark event rejects invalid URLs" do
    test "rejects external URL — does not store bookmark", %{conn: conn} do
      user = user_fixture()
      {:ok, lv, _html} = live(conn |> log_in_user(user), ~p"/connections")
      render_submit(lv, "add_bookmark", %{"url" => "https://evil.com", "name" => "Evil"})
      assert Identity.list_bookmarks(user.id) == []
    end

    test "rejects path traversal — does not store bookmark", %{conn: conn} do
      user = user_fixture()
      {:ok, lv, _html} = live(conn |> log_in_user(user), ~p"/connections")
      render_submit(lv, "add_bookmark", %{"url" => "/connections/../admin", "name" => "Traversal"})
      assert Identity.list_bookmarks(user.id) == []
    end
  end

  # ---------------------------------------------------------------------------
  # Regression — existing navigation still works
  # ---------------------------------------------------------------------------

  describe "navigation regression" do
    test "Home link renders at /", %{conn: conn} do
      user = user_fixture()
      {:ok, _lv, html} = live(conn |> log_in_user(user), ~p"/")

      assert html =~ ~s(href="/")
      assert html =~ "Home"
    end

    test "Management flyout trigger renders", %{conn: conn} do
      user = user_fixture()
      {:ok, _lv, html} = live(conn |> log_in_user(user), ~p"/")

      assert html =~ ~s(data-sidebar-flyout-toggle="management")
      assert html =~ "Management"
    end

    test "Favorites flyout trigger renders", %{conn: conn} do
      user = user_fixture()
      {:ok, _lv, html} = live(conn |> log_in_user(user), ~p"/")

      assert html =~ ~s(data-sidebar-flyout-toggle="favorites")
      assert html =~ "Favorites"
    end

    test "bookmark_popup_open starts false", %{conn: conn} do
      user = user_fixture()
      {:ok, lv, _html} = live(conn |> log_in_user(user), ~p"/connections")

      # Popup is not rendered when bookmark_popup_open is false
      refute render(lv) =~ ~s(id="bookmark-popup")
    end
  end
end
