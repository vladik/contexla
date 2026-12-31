defmodule Contexla.Platform.Test.Web.ApplicationsTagsLiveTest do
  use Contexla.Platform.Test.Support.ConnCase, async: false

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Contexla.Platform.{Applications, Categorization}

  setup %{conn: conn} do
    admin = admin_fixture()
    conn = log_in_user(conn, admin)
    ctx = user_context_fixture(admin)

    {:ok, instance} =
      Applications.create_instance(ctx, %{
        "application_id" => "com.contexla.test.application",
        "name" => "Tags Test Instance",
        "config" => %{}
      })

    %{conn: conn, admin: admin, ctx: ctx, instance: instance}
  end

  # ── Instance Settings tags section ────────────────────────────────────────

  describe "Instance Settings — Tags panel" do
    test "renders Tags panel with label and hint", %{conn: conn, instance: instance} do
      {:ok, _view, html} = live(conn, ~p"/applications/#{instance.id}/settings")

      assert html =~ "Tags"
      assert html =~ "Changes are saved when you click Save settings below."
    end

    test "shows existing assigned tags as chips on mount", %{
      conn: conn,
      ctx: ctx,
      instance: instance
    } do
      {:ok, _} =
        Categorization.create_and_assign_tag(
          ctx,
          "application_instance",
          instance.id,
          "Production"
        )

      {:ok, _view, html} = live(conn, ~p"/applications/#{instance.id}/settings")

      assert html =~ "Production"
    end

    test "assigns an existing catalog tag and refreshes chips", %{
      conn: conn,
      ctx: ctx,
      instance: instance
    } do
      {:ok, other} =
        Applications.create_instance(ctx, %{
          "application_id" => "com.contexla.test.application",
          "name" => "Other Inst",
          "config" => %{}
        })

      {:ok, existing_tag} =
        Categorization.create_and_assign_tag(ctx, "application_instance", other.id, "Shared")

      {:ok, view, _html} = live(conn, ~p"/applications/#{instance.id}/settings")

      html = render_click(view, "assign_tag", %{"tag_id" => existing_tag.id})

      assert html =~ "Shared"
    end

    test "creates a new tag and shows chip", %{conn: conn, instance: instance} do
      {:ok, view, _html} = live(conn, ~p"/applications/#{instance.id}/settings")

      html = render_click(view, "create_and_assign_tag", %{"name" => "NewTag"})

      assert html =~ "NewTag"
    end

    test "create case-variant reuses the catalog tag", %{
      conn: conn,
      ctx: ctx,
      instance: instance
    } do
      {:ok, other} =
        Applications.create_instance(ctx, %{
          "application_id" => "com.contexla.test.application",
          "name" => "Case Inst",
          "config" => %{}
        })

      {:ok, existing} =
        Categorization.create_and_assign_tag(ctx, "application_instance", other.id, "STAGING")

      {:ok, view, _html} = live(conn, ~p"/applications/#{instance.id}/settings")

      html = render_click(view, "create_and_assign_tag", %{"name" => "staging"})

      # The original casing should appear (winning display name preserved)
      assert html =~ "STAGING"
      refute html =~ "staging"

      # Only one catalog tag exists
      assert 1 == Enum.count(Categorization.list_tags(user_context_fixture(admin_fixture())))

      _ = existing
    end

    test "removes a tag and chip disappears", %{conn: conn, ctx: ctx, instance: instance} do
      {:ok, tag} =
        Categorization.create_and_assign_tag(ctx, "application_instance", instance.id, "ToRemove")

      {:ok, view, html} = live(conn, ~p"/applications/#{instance.id}/settings")
      assert html =~ "ToRemove"

      html = render_click(view, "remove_catalog_tag", %{"tag_id" => tag.id})

      refute html =~ "ToRemove"
    end

    test "removal does not delete the catalog tag", %{conn: conn, ctx: ctx, instance: instance} do
      {:ok, tag} =
        Categorization.create_and_assign_tag(ctx, "application_instance", instance.id, "Retained")

      {:ok, view, _html} = live(conn, ~p"/applications/#{instance.id}/settings")
      render_click(view, "remove_catalog_tag", %{"tag_id" => tag.id})

      all_tags = Categorization.list_tags(ctx)
      assert Enum.any?(all_tags, &(&1.id == tag.id))
    end

    test "shows flash error when 20-tag limit is reached", %{
      conn: conn,
      ctx: ctx,
      instance: instance
    } do
      for i <- 1..20 do
        {:ok, _} =
          Categorization.create_and_assign_tag(
            ctx,
            "application_instance",
            instance.id,
            "LT #{i}"
          )
      end

      {:ok, view, _html} = live(conn, ~p"/applications/#{instance.id}/settings")

      html = render_click(view, "create_and_assign_tag", %{"name" => "One More"})

      assert html =~ "already has 20 tags"
    end

    test "filter_catalog_tags shows matching suggestions in dropdown", %{
      conn: conn,
      ctx: ctx,
      instance: instance
    } do
      {:ok, other} =
        Applications.create_instance(ctx, %{
          "application_id" => "com.contexla.test.application",
          "name" => "Filter Other",
          "config" => %{}
        })

      {:ok, _} =
        Categorization.create_and_assign_tag(ctx, "application_instance", other.id, "Alpha")

      {:ok, _} =
        Categorization.create_and_assign_tag(ctx, "application_instance", other.id, "Beta")

      {:ok, _} =
        Categorization.create_and_assign_tag(ctx, "application_instance", other.id, "Gamma")

      {:ok, view, _html} = live(conn, ~p"/applications/#{instance.id}/settings")

      html = render_change(view, "filter_catalog_tags", %{"filter" => "al"})

      assert html =~ "Alpha"
      refute html =~ "Beta"
      refute html =~ "Gamma"
    end

    test "dismiss_catalog_tags clears filter", %{conn: conn, instance: instance} do
      {:ok, view, _html} = live(conn, ~p"/applications/#{instance.id}/settings")

      render_change(view, "filter_catalog_tags", %{"filter" => "partial"})
      html = render_click(view, "dismiss_catalog_tags", %{})

      # Create button should not appear after clearing
      refute html =~ ~s(Create "partial")
    end

    test "Tags panel is visible to non-admin users", %{instance: instance} do
      user = user_fixture()
      user_conn = log_in_user(build_conn(), user)

      {:ok, _view, html} = live(user_conn, ~p"/applications/#{instance.id}/settings")

      assert html =~ "Tags"
      assert html =~ "Changes are saved when you click Save settings below."
    end

    test "silently ignores empty name without crashing", %{conn: conn, instance: instance} do
      {:ok, view, _html} = live(conn, ~p"/applications/#{instance.id}/settings")

      html = render_click(view, "create_and_assign_tag", %{"name" => ""})

      # Empty name guard returns noreply without flash — panel remains visible
      assert html =~ "Tags"
      refute html =~ "Invalid tag"
    end

    # ── Deferred save regression tests ──────────────────────────────────────────

    test "new tag chip appears immediately but is not persisted until Save", %{
      conn: conn,
      ctx: ctx,
      instance: instance
    } do
      {:ok, view, _html} = live(conn, ~p"/applications/#{instance.id}/settings")

      html = render_click(view, "create_and_assign_tag", %{"name" => "PendingTag"})

      # Chip is visible in the UI
      assert html =~ "PendingTag"

      # Tag does NOT exist in the DB yet
      refute Enum.any?(Categorization.list_tags(ctx), &(&1.name == "PendingTag"))
    end

    test "pending tag is discarded when removed before Save", %{
      conn: conn,
      ctx: ctx,
      instance: instance
    } do
      {:ok, view, _html} = live(conn, ~p"/applications/#{instance.id}/settings")

      html = render_click(view, "create_and_assign_tag", %{"name" => "EphemeralTag"})

      # Still not in DB
      refute Enum.any?(Categorization.list_tags(ctx), &(&1.name == "EphemeralTag"))

      # Instance starts with no tags so the only chip UUID is the pending one
      [[_, temp_id]] = Regex.scan(~r/phx-value-tag_id="([0-9a-f-]{36})"/, html)

      render_click(view, "remove_catalog_tag", %{"tag_id" => temp_id})

      # Chip gone and still not in DB
      html = render(view)
      refute html =~ "EphemeralTag"
      refute Enum.any?(Categorization.list_tags(ctx), &(&1.name == "EphemeralTag"))
    end

    test "navigating away without saving leaves DB unchanged", %{
      conn: conn,
      ctx: ctx,
      instance: instance
    } do
      {:ok, tag} =
        Categorization.create_and_assign_tag(ctx, "application_instance", instance.id, "Existing")

      {:ok, view, _html} = live(conn, ~p"/applications/#{instance.id}/settings")

      # Remove an existing tag and add a pending one — do NOT save
      render_click(view, "remove_catalog_tag", %{"tag_id" => tag.id})
      render_click(view, "create_and_assign_tag", %{"name" => "Unsaved"})

      # DB is unchanged from before we opened the form
      {:ok, still_assigned} =
        Categorization.list_resource_tags(ctx, "application_instance", instance.id)

      assert Enum.any?(still_assigned, &(&1.id == tag.id))
      refute Enum.any?(Categorization.list_tags(ctx), &(&1.name == "Unsaved"))
    end
  end

  # ── Instance row tag badges ────────────────────────────────────────────────

  describe "Applications index — tag badges on instance rows" do
    test "renders with no badge for untagged instances", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/applications")

      assert html =~ "Tags Test Instance"
      refute html =~ "+1 more"
    end

    test "shows up to three tag badges per row", %{conn: conn, ctx: ctx, instance: instance} do
      for name <- ["Alpha", "Beta", "Gamma"] do
        {:ok, _} =
          Categorization.create_and_assign_tag(ctx, "application_instance", instance.id, name)
      end

      {:ok, _view, html} = live(conn, ~p"/applications")

      assert html =~ "Alpha"
      assert html =~ "Beta"
      assert html =~ "Gamma"
      refute html =~ "+1 more"
    end

    test "shows +N more badge when more than three tags assigned", %{
      conn: conn,
      ctx: ctx,
      instance: instance
    } do
      for name <- ["Alpha", "Beta", "Delta", "Gamma"] do
        {:ok, _} =
          Categorization.create_and_assign_tag(ctx, "application_instance", instance.id, name)
      end

      {:ok, _view, html} = live(conn, ~p"/applications")

      assert html =~ "+1 more"
    end

    test "batch load includes untagged instances and tagged ones correctly", %{
      conn: conn,
      ctx: ctx,
      instance: instance
    } do
      {:ok, _other} =
        Applications.create_instance(ctx, %{
          "application_id" => "com.contexla.test.application",
          "name" => "Untagged Instance",
          "config" => %{}
        })

      {:ok, _} =
        Categorization.create_and_assign_tag(
          ctx,
          "application_instance",
          instance.id,
          "OnlyOnOne"
        )

      {:ok, _view, html} = live(conn, ~p"/applications")

      assert html =~ "OnlyOnOne"
      assert html =~ "Untagged Instance"
    end
  end
end
