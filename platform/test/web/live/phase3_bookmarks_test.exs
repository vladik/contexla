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
