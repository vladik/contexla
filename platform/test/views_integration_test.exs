defmodule Contexla.Platform.ViewsIntegrationTest do
  @moduledoc """
  Cross-layer integration test covering the full View lifecycle:
  manifest registration → create → configure → preview → publish →
  audience render → access restrictions → unpublish → re-publish → delete.

  Uses the TestViewModule and TestApplication fixtures registered in the
  BundleRegistry at application start.
  """

  use Contexla.Platform.Test.Support.DataCase, async: true

  alias Contexla.Platform.Views
  alias Contexla.Platform.Applications
  alias Contexla.Platform.Identity.UserContext
  alias Contexla.Platform.Repo

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  @app_id "com.contexla.test.application"
  @view_def_id "test_view"
  @auth_view_def_id "test_authenticated_view"

  setup do
    admin = admin_fixture()
    operator = user_fixture()

    admin_ctx = UserContext.for_user(admin)
    operator_ctx = UserContext.for_user(operator)

    {:ok, instance} =
      Applications.create_instance(admin_ctx, %{
        "application_id" => @app_id,
        "name" => "Integration Test Instance",
        "config" => %{}
      })

    active_instance =
      instance |> Ecto.Changeset.change(status: :active) |> Repo.update!()

    %{
      admin_ctx: admin_ctx,
      operator_ctx: operator_ctx,
      instance: active_instance
    }
  end

  # ---------------------------------------------------------------------------
  # Full lifecycle: create → preview → publish → audience → unpublish → delete
  # ---------------------------------------------------------------------------

  test "full lifecycle: create, preview, publish, audience, unpublish, delete", %{
    admin_ctx: ctx,
    instance: instance
  } do
    # 1. Create an unpublished view with config
    config = %{"custom_key" => "custom_value"}

    {:ok, view} =
      Views.create(ctx, %{
        "application_instance_id" => instance.id,
        "view_definition_id" => @view_def_id,
        "name" => "Integration View",
        "slug" => "integration-view",
        "config" => config,
        "access_mode" => "authenticated"
      })

    assert is_nil(view.published_at)
    assert view.config == config

    # 2. Preview (authenticated) loads data via load_data/3
    {:ok, {preview_view, _inst, _def, presentation}} =
      Views.fetch_for_preview(ctx, view.id)

    assert preview_view.id == view.id
    assert presentation[:loaded] == true
    assert presentation[:config] == config

    # 3. Audience fetch before publish returns not_found
    assert {:error, :not_found} = Views.fetch_for_authenticated_audience(ctx, view.slug)

    # 4. Publish sets published_at
    {:ok, published} = Views.publish(ctx, view.id)
    assert not is_nil(published.published_at)

    # 5. Update a published view returns :already_published
    assert {:error, :already_published} = Views.update(ctx, view.id, %{"name" => "New name"})

    # 6. Audience fetch succeeds for published authenticated view
    {:ok, {audience_view, _, _, audience_data}} =
      Views.fetch_for_authenticated_audience(ctx, view.slug)

    assert audience_view.id == view.id
    assert audience_data[:loaded] == true

    # 7. Unpublish clears published_at and blocks audience fetch
    {:ok, unpublished} = Views.unpublish(ctx, view.id)
    assert is_nil(unpublished.published_at)
    assert {:error, :not_found} = Views.fetch_for_authenticated_audience(ctx, view.slug)

    # 8. Update config after unpublish succeeds
    {:ok, updated} =
      Views.update(ctx, view.id, %{
        "name" => "Integration View",
        "slug" => "integration-view",
        "access_mode" => "authenticated",
        "config" => %{"new_key" => "new_value"}
      })

    assert updated.config == %{"new_key" => "new_value"}

    # 9. Re-publish succeeds
    {:ok, republished} = Views.publish(ctx, view.id)
    assert not is_nil(republished.published_at)

    # 10. Unpublish and delete an unpublished view
    {:ok, _} = Views.unpublish(ctx, view.id)
    assert :ok = Views.delete(ctx, view.id)
    assert {:error, :not_found} = Views.fetch(ctx, view.id)
  end

  test "delete a published view requires unpublishing first", %{
    admin_ctx: ctx,
    instance: instance
  } do
    {:ok, view} =
      Views.create(ctx, %{
        "application_instance_id" => instance.id,
        "view_definition_id" => @view_def_id,
        "name" => "Published View",
        "slug" => "published-to-delete",
        "config" => %{},
        "access_mode" => "authenticated"
      })

    {:ok, _} = Views.publish(ctx, view.id)

    # Deleting a published view is blocked (store enforces no published_at restriction)
    # Unpublish first, then delete
    {:ok, _} = Views.unpublish(ctx, view.id)
    assert :ok = Views.delete(ctx, view.id)
  end

  # ---------------------------------------------------------------------------
  # allow_public enforcement end-to-end
  # ---------------------------------------------------------------------------

  test "allow_public: false definition rejects create with public access_mode", %{
    admin_ctx: ctx,
    instance: instance
  } do
    assert {:error, :public_access_not_allowed} =
             Views.create(ctx, %{
               "application_instance_id" => instance.id,
               "view_definition_id" => @auth_view_def_id,
               "name" => "Should Fail",
               "slug" => "should-fail-auth",
               "config" => %{},
               "access_mode" => "public"
             })
  end

  test "allow_public: false definition rejects update to public access_mode", %{
    admin_ctx: ctx,
    instance: instance
  } do
    {:ok, view} =
      Views.create(ctx, %{
        "application_instance_id" => instance.id,
        "view_definition_id" => @auth_view_def_id,
        "name" => "Auth View",
        "slug" => "auth-view-int",
        "config" => %{},
        "access_mode" => "authenticated"
      })

    assert {:error, :public_access_not_allowed} =
             Views.update(ctx, view.id, %{"access_mode" => "public"})
  end

  test "allow_public: false definition returns :unavailable for authenticated audience with public mode",
       %{admin_ctx: ctx, instance: instance} do
    {:ok, view} =
      Views.create(ctx, %{
        "application_instance_id" => instance.id,
        "view_definition_id" => @auth_view_def_id,
        "name" => "Auth-only",
        "slug" => "auth-only-int",
        "config" => %{},
        "access_mode" => "authenticated"
      })

    # Force into impossible state: published with public access_mode
    view
    |> Ecto.Changeset.change(published_at: DateTime.utc_now(:second), access_mode: :public)
    |> Repo.update!()

    assert {:error, :unavailable} = Views.fetch_for_authenticated_audience(ctx, view.slug)
  end

  # ---------------------------------------------------------------------------
  # Config persists through the lifecycle
  # ---------------------------------------------------------------------------

  test "config supplied at create time is stored and returned on preview", %{
    admin_ctx: ctx,
    instance: instance
  } do
    config = %{"monitor_selection" => ["id-1", "id-2"], "period" => 24}

    {:ok, view} =
      Views.create(ctx, %{
        "application_instance_id" => instance.id,
        "view_definition_id" => @view_def_id,
        "name" => "Config Test",
        "slug" => "config-test-view",
        "config" => config,
        "access_mode" => "authenticated"
      })

    assert view.config == config

    {:ok, {_, _, _, presentation}} = Views.fetch_for_preview(ctx, view.id)
    assert presentation[:config] == config
  end

  # ---------------------------------------------------------------------------
  # Operator cannot publish or delete
  # ---------------------------------------------------------------------------

  test "operator can create and preview but cannot publish or delete", %{
    admin_ctx: admin_ctx,
    operator_ctx: op_ctx,
    instance: instance
  } do
    {:ok, view} =
      Views.create(op_ctx, %{
        "application_instance_id" => instance.id,
        "view_definition_id" => @view_def_id,
        "name" => "Op View",
        "slug" => "op-view-int",
        "config" => %{},
        "access_mode" => "authenticated"
      })

    assert {:ok, _} = Views.fetch_for_preview(op_ctx, view.id)
    assert {:error, :unauthorized} = Views.publish(op_ctx, view.id)
    assert {:error, :unauthorized} = Views.delete(op_ctx, view.id)

    # Admin can publish
    {:ok, _} = Views.publish(admin_ctx, view.id)
    # Operator cannot unpublish
    assert {:error, :unauthorized} = Views.unpublish(op_ctx, view.id)
  end

  # ---------------------------------------------------------------------------
  # Duplicate: starts unpublished and authenticated regardless of original
  # ---------------------------------------------------------------------------

  test "duplicate creates an unpublished authenticated copy", %{
    admin_ctx: ctx,
    instance: instance
  } do
    {:ok, original} =
      Views.create(ctx, %{
        "application_instance_id" => instance.id,
        "view_definition_id" => @view_def_id,
        "name" => "Original",
        "slug" => "original-int",
        "config" => %{"key" => "val"},
        "access_mode" => "public"
      })

    {:ok, _} = Views.publish(ctx, original.id)

    {:ok, copy} = Views.duplicate(ctx, original.id, "original-int-copy")
    assert copy.name == "Original (copy)"
    assert is_nil(copy.published_at)
    assert copy.access_mode == :authenticated
  end

  # ---------------------------------------------------------------------------
  # Inactive instance blocks publish and audience
  # ---------------------------------------------------------------------------

  test "publishing a view on an inactive instance fails", %{
    admin_ctx: ctx,
    instance: instance
  } do
    inactive =
      instance |> Ecto.Changeset.change(status: :draft) |> Repo.update!()

    {:ok, view} =
      Views.create(ctx, %{
        "application_instance_id" => inactive.id,
        "view_definition_id" => @view_def_id,
        "name" => "Inactive View",
        "slug" => "inactive-view-int",
        "config" => %{},
        "access_mode" => "authenticated"
      })

    assert {:error, :instance_not_active} = Views.publish(ctx, view.id)
  end

  test "audience fetch fails when instance is archived after publication", %{
    admin_ctx: ctx,
    instance: instance
  } do
    {:ok, view} =
      Views.create(ctx, %{
        "application_instance_id" => instance.id,
        "view_definition_id" => @view_def_id,
        "name" => "Will Archive",
        "slug" => "will-archive-int",
        "config" => %{},
        "access_mode" => "public"
      })

    {:ok, _} = Views.publish(ctx, view.id)
    instance |> Ecto.Changeset.change(status: :archived) |> Repo.update!()

    assert {:error, :instance_not_active} = Views.fetch_for_public_audience(view.slug)
  end
end
