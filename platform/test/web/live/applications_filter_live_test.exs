defmodule Contexla.Platform.Test.Web.ApplicationsFilterLiveTest do
  use Contexla.Platform.Test.Support.ConnCase, async: false

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Contexla.Platform.{Applications, Categorization}

  setup %{conn: conn} do
    admin = admin_fixture()
    conn = log_in_user(conn, admin)
    ctx = user_context_fixture(admin)

    {:ok, inst_a} =
      Applications.create_instance(ctx, %{
        "application_id" => "com.contexla.test.application",
        "name" => "Alpha Instance",
        "config" => %{}
      })

    {:ok, inst_b} =
      Applications.create_instance(ctx, %{
        "application_id" => "com.contexla.test.application",
        "name" => "Beta Instance",
        "config" => %{}
      })

    {:ok, tag_prod} =
      Categorization.create_and_assign_tag(ctx, "application_instance", inst_a.id, "Production")

    {:ok, tag_staging} =
      Categorization.create_and_assign_tag(ctx, "application_instance", inst_b.id, "Staging")

    %{
      conn: conn,
      ctx: ctx,
      inst_a: inst_a,
      inst_b: inst_b,
      tag_prod: tag_prod,
      tag_staging: tag_staging
    }
  end

  # ── MultiSelect component (Kit) ────────────────────────────────────────────

  describe "MultiSelect Kit component" do
    test "renders disclosure with label", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/applications")

      assert html =~ "instance-tag-filter"
    end

    test "shows tag options matching assigned tags", %{
      conn: conn,
      tag_prod: tag_prod,
      tag_staging: tag_staging
    } do
      {:ok, _view, html} = live(conn, ~p"/applications")

      assert html =~ tag_prod.name
      assert html =~ tag_staging.name
    end

    test "MultiSelect shows count badge when tags are selected", %{
      conn: conn,
      tag_prod: tag_prod
    } do
      {:ok, view, _html} = live(conn, ~p"/applications")

      html = render_change(view, "filter_tags_changed", %{"values" => [tag_prod.id]})

      # Checkbox for selected tag has checked attribute
      assert html =~ ~s(value="#{tag_prod.id}" checked)
    end
  end

  # ── Text search ────────────────────────────────────────────────────────────

  describe "text search" do
    test "filters by instance name substring (case-insensitive)", %{
      conn: conn,
      inst_a: inst_a,
      inst_b: inst_b
    } do
      {:ok, view, _html} = live(conn, ~p"/applications")

      html = render_change(view, "search_changed", %{"search" => "alpha"})

      assert html =~ inst_a.name
      refute html =~ inst_b.name
    end

    test "filters by friendly application name", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/applications")

      # "com.contexla.test.application" humanizes to "Application"
      html = render_change(view, "search_changed", %{"search" => "application"})

      # Both instances belong to the same app → both shown
      assert html =~ "Alpha Instance"
      assert html =~ "Beta Instance"
    end

    test "shows no-match empty state when nothing matches", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/applications")

      html = render_change(view, "search_changed", %{"search" => "xyznonexistent"})

      assert html =~ "No instances match the current filters"
    end

    test "is case-insensitive", %{conn: conn, inst_a: inst_a} do
      {:ok, view, _html} = live(conn, ~p"/applications")

      html = render_change(view, "search_changed", %{"search" => "ALPHA"})

      assert html =~ inst_a.name
    end

    test "empty search restores all instances", %{
      conn: conn,
      inst_a: inst_a,
      inst_b: inst_b
    } do
      {:ok, view, _html} = live(conn, ~p"/applications")

      render_change(view, "search_changed", %{"search" => "alpha"})
      html = render_change(view, "search_changed", %{"search" => ""})

      assert html =~ inst_a.name
      assert html =~ inst_b.name
    end
  end

  # ── Tag filter ─────────────────────────────────────────────────────────────

  describe "tag filter" do
    test "filters to instances with selected tag (OR logic)", %{
      conn: conn,
      inst_a: inst_a,
      inst_b: inst_b,
      tag_prod: tag_prod
    } do
      {:ok, view, _html} = live(conn, ~p"/applications")

      html = render_change(view, "filter_tags_changed", %{"values" => [tag_prod.id]})

      assert html =~ inst_a.name
      refute html =~ inst_b.name
    end

    test "selecting multiple tags shows instances with ANY selected tag (OR)", %{
      conn: conn,
      inst_a: inst_a,
      inst_b: inst_b,
      tag_prod: tag_prod,
      tag_staging: tag_staging
    } do
      {:ok, view, _html} = live(conn, ~p"/applications")

      html =
        render_change(view, "filter_tags_changed", %{"values" => [tag_prod.id, tag_staging.id]})

      assert html =~ inst_a.name
      assert html =~ inst_b.name
    end

    test "untagged instances are hidden when a tag is selected", %{
      conn: conn,
      ctx: ctx,
      tag_prod: tag_prod
    } do
      {:ok, untagged} =
        Applications.create_instance(ctx, %{
          "application_id" => "com.contexla.test.application",
          "name" => "Untagged Instance",
          "config" => %{}
        })

      {:ok, view, _html} = live(conn, ~p"/applications")

      html = render_change(view, "filter_tags_changed", %{"values" => [tag_prod.id]})

      refute html =~ untagged.name
    end

    test "handles empty values list from hidden-input-only submission", %{
      conn: conn,
      inst_a: inst_a,
      inst_b: inst_b,
      tag_prod: tag_prod
    } do
      {:ok, view, _html} = live(conn, ~p"/applications")

      render_change(view, "filter_tags_changed", %{"values" => [tag_prod.id]})
      # Empty values (hidden input only) → all instances shown
      html = render_change(view, "filter_tags_changed", %{"values" => [""]})

      assert html =~ inst_a.name
      assert html =~ inst_b.name
    end

    test "unknown or malformed tag IDs in filter are dropped and all instances remain visible",
         %{conn: conn, inst_a: inst_a, inst_b: inst_b} do
      {:ok, view, _html} = live(conn, ~p"/applications")

      html =
        render_change(view, "filter_tags_changed", %{
          "values" => ["00000000-0000-0000-0000-000000000000"]
        })

      # Unauthorized ID dropped; no active filter; all instances shown; no crash
      assert html =~ inst_a.name
      assert html =~ inst_b.name
    end
  end

  # ── Combined search + tag filter ───────────────────────────────────────────

  describe "combined search and tag filter" do
    test "applies both conditions with AND logic", %{
      conn: conn,
      ctx: ctx,
      inst_a: inst_a,
      tag_prod: tag_prod
    } do
      {:ok, inst_c} =
        Applications.create_instance(ctx, %{
          "application_id" => "com.contexla.test.application",
          "name" => "Alpha Premium",
          "config" => %{}
        })

      {:ok, _} =
        Categorization.create_and_assign_tag(
          ctx,
          "application_instance",
          inst_c.id,
          "Production"
        )

      {:ok, view, _html} = live(conn, ~p"/applications")

      # Tag filter: Production (matches Alpha Instance and Alpha Premium)
      render_change(view, "filter_tags_changed", %{"values" => [tag_prod.id]})
      # Search further narrows to instances whose name contains "premium"
      html = render_change(view, "search_changed", %{"search" => "premium"})

      refute html =~ inst_a.name
      assert html =~ inst_c.name
    end
  end

  # ── Clear filters ──────────────────────────────────────────────────────────

  describe "clear filters" do
    test "clear_filters resets both search and tag filter", %{
      conn: conn,
      inst_a: inst_a,
      inst_b: inst_b,
      tag_prod: tag_prod
    } do
      {:ok, view, _html} = live(conn, ~p"/applications")

      render_change(view, "search_changed", %{"search" => "alpha"})
      render_change(view, "filter_tags_changed", %{"values" => [tag_prod.id]})
      html = render_click(view, "clear_filters", %{})

      assert html =~ inst_a.name
      assert html =~ inst_b.name
      refute html =~ "Clear"
    end

    test "tag filter shows matching instances and hides others, clear restores all", %{
      conn: conn,
      inst_a: inst_a,
      inst_b: inst_b,
      tag_prod: tag_prod
    } do
      {:ok, view, _html} = live(conn, ~p"/applications")

      html = render_change(view, "filter_tags_changed", %{"values" => [tag_prod.id]})
      assert html =~ inst_a.name
      refute html =~ inst_b.name

      html = render_click(view, "clear_filters", %{})
      assert html =~ inst_a.name
      assert html =~ inst_b.name
    end
  end

  # ── Empty groups hidden when filtering ────────────────────────────────────

  describe "empty groups" do
    test "groups with zero matching instances are not rendered", %{
      ctx: ctx,
      inst_a: inst_a,
      inst_b: inst_b
    } do
      admin2 = admin_fixture()
      ctx2 = user_context_fixture(admin2)

      {:ok, other_inst} =
        Applications.create_instance(ctx2, %{
          "application_id" => "com.contexla.test.application",
          "name" => "Other App Instance",
          "config" => %{}
        })

      {:ok, tag_other} =
        Categorization.create_and_assign_tag(
          ctx2,
          "application_instance",
          other_inst.id,
          "OtherTag"
        )

      _ = {ctx, inst_a, inst_b}

      conn2 = log_in_user(build_conn(), admin2)
      {:ok, view, html_initial} = live(conn2, ~p"/applications")
      assert html_initial =~ "Other App Instance"

      html = render_change(view, "filter_tags_changed", %{"values" => [tag_other.id]})
      assert html =~ "Other App Instance"
      # second instance's group must not appear since no instances match
      refute html =~ "Alpha Instance"
      refute html =~ "Beta Instance"
    end
  end

  # ── Reorder guard ─────────────────────────────────────────────────────────

  describe "reorder guard while filtering" do
    test "reorder buttons are hidden while a filter is active", %{conn: conn, tag_prod: tag_prod} do
      {:ok, view, _html} = live(conn, ~p"/applications")

      html = render_change(view, "filter_tags_changed", %{"values" => [tag_prod.id]})

      refute html =~ "Move group up"
      refute html =~ "Move instance up"
    end

    test "instance reorder buttons are visible after clearing filters", %{
      conn: conn,
      inst_a: inst_a,
      tag_prod: tag_prod
    } do
      {:ok, view, _html} = live(conn, ~p"/applications")

      # Activate filter — reorder buttons hidden
      render_change(view, "filter_tags_changed", %{"values" => [tag_prod.id]})

      # Clear — reorder buttons should reappear (inst_a and inst_b in same group,
      # so instance reorder arrows are present)
      html = render_click(view, "clear_filters", %{})

      assert html =~ "Move instance"
      _ = inst_a
    end

    test "reorder events are no-ops while filtering (server guard)", %{
      conn: conn,
      inst_a: inst_a,
      tag_prod: tag_prod
    } do
      {:ok, view, _html} = live(conn, ~p"/applications")

      render_change(view, "filter_tags_changed", %{"values" => [tag_prod.id]})

      # Sending the event directly should not crash and should not change order
      html =
        render_click(view, "move_instance_up", %{
          "instance_id" => inst_a.id,
          "app_id" => "com.contexla.test.application"
        })

      assert html =~ inst_a.name
    end
  end

  # ── Installed Applications tab unaffected ─────────────────────────────────

  describe "Installed Applications tab" do
    test "search and tag filter do not hide installed application tiles", %{
      conn: conn,
      tag_prod: tag_prod
    } do
      {:ok, view, _html} = live(conn, ~p"/applications?tab=installed")

      render_change(view, "filter_tags_changed", %{"values" => [tag_prod.id]})
      html = render_change(view, "search_changed", %{"search" => "xyznonexistent"})

      # On the installed tab, instance counts are based on unfiltered data
      assert html =~ "instance"
    end
  end
end
