defmodule Contexla.Platform.Test.ViewsTest do
  use Contexla.Platform.Test.Support.DataCase, async: true

  alias Contexla.Platform.Views
  alias Contexla.Platform.Views.View
  alias Contexla.Platform.Applications
  alias Contexla.Platform.Repo

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  @app_id "com.contexla.test.application"
  @view_def_id "test_view"
  @auth_view_def_id "test_authenticated_view"

  setup do
    admin = admin_fixture()
    operator = user_fixture()

    admin_ctx = Contexla.Platform.Identity.UserContext.for_user(admin)
    operator_ctx = Contexla.Platform.Identity.UserContext.for_user(operator)

    {:ok, instance} =
      Applications.create_instance(admin_ctx, %{
        "application_id" => @app_id,
        "name" => "Test Instance",
        "config" => %{}
      })

    active_instance =
      instance
      |> Ecto.Changeset.change(status: :active)
      |> Repo.update!()

    %{
      admin_ctx: admin_ctx,
      operator_ctx: operator_ctx,
      instance: active_instance
    }
  end

  defp view_attrs(instance, overrides \\ %{}) do
    Map.merge(
      %{
        "application_instance_id" => instance.id,
        "view_definition_id" => @view_def_id,
        "name" => "My Status Page",
        "slug" => "my-status-page",
        "config" => %{},
        "access_mode" => "authenticated"
      },
      overrides
    )
  end

  # ---------------------------------------------------------------------------
  # list/1 and fetch/2
  # ---------------------------------------------------------------------------

  test "list/1 returns empty list when no views exist", %{admin_ctx: ctx} do
    assert {:ok, []} = Views.list(ctx)
  end

  test "list/1 is accessible to operators", %{operator_ctx: ctx, instance: instance} do
    {:ok, _} = Views.create(ctx, view_attrs(instance))
    assert {:ok, [%View{}]} = Views.list(ctx)
  end

  test "list/1 rejects unauthenticated context" do
    anon_ctx = %Contexla.Platform.Identity.UserContext{}
    assert {:error, :unauthorized} = Views.list(anon_ctx)
  end

  test "fetch/2 returns the view by ID", %{admin_ctx: ctx, instance: instance} do
    {:ok, view} = Views.create(ctx, view_attrs(instance))
    assert {:ok, fetched} = Views.fetch(ctx, view.id)
    assert fetched.id == view.id
  end

  test "fetch/2 returns not_found for unknown ID", %{admin_ctx: ctx} do
    assert {:error, :not_found} = Views.fetch(ctx, Ecto.UUID.generate())
  end

  # ---------------------------------------------------------------------------
  # create/2
  # ---------------------------------------------------------------------------

  test "create/2 persists a valid view", %{admin_ctx: ctx, instance: instance} do
    assert {:ok, view} = Views.create(ctx, view_attrs(instance))
    assert view.name == "My Status Page"
    assert view.slug == "my-status-page"
    assert view.access_mode == :authenticated
    assert is_nil(view.published_at)
    assert view.application_instance_id == instance.id
    assert view.view_definition_id == @view_def_id
  end

  test "create/2 is accessible to operators", %{operator_ctx: ctx, instance: instance} do
    assert {:ok, %View{}} = Views.create(ctx, view_attrs(instance))
  end

  test "create/2 rejects an unauthorized context", %{instance: instance} do
    anon_ctx = %Contexla.Platform.Identity.UserContext{}
    assert {:error, :unauthorized} = Views.create(anon_ctx, view_attrs(instance))
  end

  test "create/2 fails on duplicate slug", %{admin_ctx: ctx, instance: instance} do
    assert {:ok, _} = Views.create(ctx, view_attrs(instance))

    assert {:error, %Ecto.Changeset{}} =
             Views.create(ctx, view_attrs(instance, %{"name" => "Other"}))
  end

  test "create/2 rejects invalid slug format", %{admin_ctx: ctx, instance: instance} do
    assert {:error, %Ecto.Changeset{} = cs} =
             Views.create(ctx, view_attrs(instance, %{"slug" => "UPPERCASE"}))

    assert [slug: {_, _}] = cs.errors
  end

  test "create/2 rejects slug with leading hyphen", %{admin_ctx: ctx, instance: instance} do
    assert {:error, %Ecto.Changeset{}} =
             Views.create(ctx, view_attrs(instance, %{"slug" => "-bad-slug"}))
  end

  test "create/2 fails when definition not found", %{admin_ctx: ctx, instance: instance} do
    assert {:error, :definition_not_found} =
             Views.create(ctx, view_attrs(instance, %{"view_definition_id" => "nonexistent"}))
  end

  test "create/2 fails when instance not found", %{admin_ctx: ctx} do
    attrs = view_attrs(%{id: Ecto.UUID.generate()})
    assert {:error, :instance_not_found} = Views.create(ctx, attrs)
  end

  test "same view_definition_id in two different instances resolves independently",
       %{admin_ctx: ctx, instance: instance} do
    {:ok, second_instance} =
      Applications.create_instance(ctx, %{
        "application_id" => @app_id,
        "name" => "Second Instance",
        "config" => %{}
      })

    second_instance =
      second_instance |> Ecto.Changeset.change(status: :active) |> Repo.update!()

    {:ok, view1} =
      Views.create(ctx, %{
        "application_instance_id" => instance.id,
        "view_definition_id" => @view_def_id,
        "name" => "View A",
        "slug" => "view-a",
        "config" => %{},
        "access_mode" => "authenticated"
      })

    {:ok, view2} =
      Views.create(ctx, %{
        "application_instance_id" => second_instance.id,
        "view_definition_id" => @view_def_id,
        "name" => "View B",
        "slug" => "view-b",
        "config" => %{},
        "access_mode" => "authenticated"
      })

    assert view1.application_instance_id == instance.id
    assert view2.application_instance_id == second_instance.id
    assert view1.view_definition_id == view2.view_definition_id
  end

  # ---------------------------------------------------------------------------
  # update/3
  # ---------------------------------------------------------------------------

  test "update/3 changes name, slug and access_mode", %{admin_ctx: ctx, instance: instance} do
    {:ok, view} = Views.create(ctx, view_attrs(instance))

    assert {:ok, updated} =
             Views.update(ctx, view.id, %{
               "name" => "Renamed",
               "slug" => "renamed-slug",
               "access_mode" => "public"
             })

    assert updated.name == "Renamed"
    assert updated.slug == "renamed-slug"
    assert updated.access_mode == :public
  end

  test "update/3 returns :already_published when view is published", %{
    admin_ctx: ctx,
    instance: instance
  } do
    {:ok, view} = Views.create(ctx, view_attrs(instance))
    {:ok, _} = Views.publish(ctx, view.id)
    assert {:error, :already_published} = Views.update(ctx, view.id, %{"name" => "New name"})
  end

  test "update/3 rejects unauthorized context", %{admin_ctx: ctx, instance: instance} do
    {:ok, view} = Views.create(ctx, view_attrs(instance))
    anon_ctx = %Contexla.Platform.Identity.UserContext{}
    assert {:error, :unauthorized} = Views.update(anon_ctx, view.id, %{"name" => "X"})
  end

  test "update/3 persists config supplied in attrs", %{admin_ctx: ctx, instance: instance} do
    {:ok, view} = Views.create(ctx, view_attrs(instance))

    assert {:ok, updated} =
             Views.update(ctx, view.id, %{
               "name" => view.name,
               "slug" => view.slug,
               "access_mode" => "authenticated",
               "config" => %{"custom_key" => "custom_value"}
             })

    assert updated.config == %{"custom_key" => "custom_value"}
  end

  # ---------------------------------------------------------------------------
  # publish/2 and unpublish/2
  # ---------------------------------------------------------------------------

  test "publish/2 sets published_at", %{admin_ctx: ctx, instance: instance} do
    {:ok, view} = Views.create(ctx, view_attrs(instance))
    assert {:ok, published} = Views.publish(ctx, view.id)
    assert not is_nil(published.published_at)
  end

  test "publish/2 requires admin role", %{
    operator_ctx: op_ctx,
    admin_ctx: admin_ctx,
    instance: instance
  } do
    {:ok, view} = Views.create(admin_ctx, view_attrs(instance))
    assert {:error, :unauthorized} = Views.publish(op_ctx, view.id)
  end

  test "publish/2 fails when instance is not active", %{admin_ctx: ctx, instance: instance} do
    draft_instance =
      instance |> Ecto.Changeset.change(status: :draft) |> Repo.update!()

    {:ok, view} =
      Views.create(ctx, %{
        "application_instance_id" => draft_instance.id,
        "view_definition_id" => @view_def_id,
        "name" => "Draft View",
        "slug" => "draft-view",
        "config" => %{},
        "access_mode" => "authenticated"
      })

    assert {:error, :instance_not_active} = Views.publish(ctx, view.id)
  end

  test "publish/2 returns :already_published on double publish", %{
    admin_ctx: ctx,
    instance: instance
  } do
    {:ok, view} = Views.create(ctx, view_attrs(instance))
    {:ok, _} = Views.publish(ctx, view.id)
    assert {:error, :already_published} = Views.publish(ctx, view.id)
  end

  test "unpublish/2 clears published_at", %{admin_ctx: ctx, instance: instance} do
    {:ok, view} = Views.create(ctx, view_attrs(instance))
    {:ok, _} = Views.publish(ctx, view.id)
    assert {:ok, unpublished} = Views.unpublish(ctx, view.id)
    assert is_nil(unpublished.published_at)
  end

  test "unpublish/2 requires admin role", %{
    operator_ctx: op_ctx,
    admin_ctx: admin_ctx,
    instance: instance
  } do
    {:ok, view} = Views.create(admin_ctx, view_attrs(instance))
    {:ok, _} = Views.publish(admin_ctx, view.id)
    assert {:error, :unauthorized} = Views.unpublish(op_ctx, view.id)
  end

  # ---------------------------------------------------------------------------
  # delete/2
  # ---------------------------------------------------------------------------

  test "delete/2 removes the view", %{admin_ctx: ctx, instance: instance} do
    {:ok, view} = Views.create(ctx, view_attrs(instance))
    assert :ok = Views.delete(ctx, view.id)
    assert {:error, :not_found} = Views.fetch(ctx, view.id)
  end

  test "delete/2 requires admin role", %{
    operator_ctx: op_ctx,
    admin_ctx: admin_ctx,
    instance: instance
  } do
    {:ok, view} = Views.create(admin_ctx, view_attrs(instance))
    assert {:error, :unauthorized} = Views.delete(op_ctx, view.id)
  end

  # ---------------------------------------------------------------------------
  # duplicate/3
  # ---------------------------------------------------------------------------

  test "duplicate/3 creates an unpublished authenticated copy", %{
    admin_ctx: ctx,
    instance: instance
  } do
    {:ok, original} = Views.create(ctx, view_attrs(instance, %{"access_mode" => "public"}))
    {:ok, _} = Views.publish(ctx, original.id)

    assert {:ok, copy} = Views.duplicate(ctx, original.id, "my-status-page-copy")
    assert copy.name == "My Status Page (copy)"
    assert copy.slug == "my-status-page-copy"
    assert is_nil(copy.published_at)
    assert copy.access_mode == :authenticated
    assert copy.application_instance_id == original.application_instance_id
    assert copy.view_definition_id == original.view_definition_id
  end

  # ---------------------------------------------------------------------------
  # audience delivery — public
  # ---------------------------------------------------------------------------

  test "fetch_for_public_audience/1 resolves a published public view", %{
    admin_ctx: ctx,
    instance: instance
  } do
    {:ok, view} =
      Views.create(ctx, view_attrs(instance, %{"access_mode" => "public"}))

    {:ok, _} = Views.publish(ctx, view.id)

    assert {:ok, {fetched, _instance, _definition, presentation}} =
             Views.fetch_for_public_audience(view.slug)

    assert fetched.id == view.id
    assert presentation[:loaded] == true
  end

  test "fetch_for_public_audience/1 returns not_found for unpublished view", %{
    admin_ctx: ctx,
    instance: instance
  } do
    {:ok, view} = Views.create(ctx, view_attrs(instance, %{"access_mode" => "public"}))
    assert {:error, :not_found} = Views.fetch_for_public_audience(view.slug)
  end

  test "fetch_for_public_audience/1 returns not_found for authenticated-only view", %{
    admin_ctx: ctx,
    instance: instance
  } do
    {:ok, view} = Views.create(ctx, view_attrs(instance, %{"access_mode" => "authenticated"}))
    {:ok, _} = Views.publish(ctx, view.id)
    assert {:error, :not_found} = Views.fetch_for_public_audience(view.slug)
  end

  test "create/2 rejects public access_mode when definition disallows public", %{
    admin_ctx: ctx,
    instance: instance
  } do
    assert {:error, :public_access_not_allowed} =
             Views.create(
               ctx,
               view_attrs(instance, %{
                 "view_definition_id" => @auth_view_def_id,
                 "access_mode" => "public",
                 "slug" => "auth-view-public"
               })
             )
  end

  test "update/3 rejects public access_mode when definition disallows public", %{
    admin_ctx: ctx,
    instance: instance
  } do
    {:ok, view} =
      Views.create(
        ctx,
        view_attrs(instance, %{
          "view_definition_id" => @auth_view_def_id,
          "access_mode" => "authenticated",
          "slug" => "auth-view-no-public"
        })
      )

    assert {:error, :public_access_not_allowed} =
             Views.update(ctx, view.id, %{"access_mode" => "public"})
  end

  test "fetch_for_public_audience/1 returns not_public for allow_public=false (defense-in-depth)",
       %{admin_ctx: ctx, instance: instance} do
    {:ok, view} =
      Views.create(
        ctx,
        view_attrs(instance, %{
          "view_definition_id" => @auth_view_def_id,
          "access_mode" => "authenticated",
          "slug" => "auth-view-defense"
        })
      )

    # Directly set published_at and access_mode to simulate an impossible state
    view
    |> Ecto.Changeset.change(published_at: DateTime.utc_now(:second), access_mode: :public)
    |> Repo.update!()

    assert {:error, :not_public} = Views.fetch_for_public_audience("auth-view-defense")
  end

  test "fetch_for_public_audience/1 returns instance_not_active when instance is archived", %{
    admin_ctx: ctx,
    instance: instance
  } do
    {:ok, view} =
      Views.create(
        ctx,
        view_attrs(instance, %{"access_mode" => "public", "slug" => "archived-view"})
      )

    {:ok, _} = Views.publish(ctx, view.id)
    instance |> Ecto.Changeset.change(status: :archived) |> Repo.update!()
    assert {:error, :instance_not_active} = Views.fetch_for_public_audience(view.slug)
  end

  # ---------------------------------------------------------------------------
  # audience delivery — authenticated
  # ---------------------------------------------------------------------------

  test "fetch_for_authenticated_audience/2 resolves a published view for logged-in user", %{
    admin_ctx: ctx,
    operator_ctx: op_ctx,
    instance: instance
  } do
    {:ok, view} = Views.create(ctx, view_attrs(instance, %{"access_mode" => "authenticated"}))
    {:ok, _} = Views.publish(ctx, view.id)

    assert {:ok, {fetched, _, _, _}} = Views.fetch_for_authenticated_audience(op_ctx, view.slug)
    assert fetched.id == view.id
  end

  test "fetch_for_authenticated_audience/2 rejects unauthenticated context" do
    anon_ctx = %Contexla.Platform.Identity.UserContext{}
    assert {:error, :unauthorized} = Views.fetch_for_authenticated_audience(anon_ctx, "any")
  end

  test "fetch_for_authenticated_audience/2 returns unavailable for public view with allow_public=false definition",
       %{admin_ctx: ctx, instance: instance} do
    {:ok, view} =
      Views.create(
        ctx,
        view_attrs(instance, %{
          "view_definition_id" => @auth_view_def_id,
          "access_mode" => "authenticated",
          "slug" => "auth-def-forced-public"
        })
      )

    # Simulate impossible state: published with public access_mode on allow_public: false definition
    view
    |> Ecto.Changeset.change(published_at: DateTime.utc_now(:second), access_mode: :public)
    |> Repo.update!()

    assert {:error, :unavailable} =
             Views.fetch_for_authenticated_audience(ctx, "auth-def-forced-public")
  end

  test "fetch_for_preview/2 returns unavailable for public view with allow_public=false definition",
       %{admin_ctx: ctx, instance: instance} do
    {:ok, view} =
      Views.create(
        ctx,
        view_attrs(instance, %{
          "view_definition_id" => @auth_view_def_id,
          "access_mode" => "authenticated",
          "slug" => "auth-def-preview-public"
        })
      )

    # Simulate impossible state: access_mode forced to public on allow_public: false definition
    view
    |> Ecto.Changeset.change(access_mode: :public)
    |> Repo.update!()

    assert {:error, :unavailable} = Views.fetch_for_preview(ctx, view.id)
  end

  # ---------------------------------------------------------------------------
  # preview
  # ---------------------------------------------------------------------------

  test "fetch_for_preview/2 resolves an unpublished view", %{
    admin_ctx: ctx,
    instance: instance
  } do
    {:ok, view} = Views.create(ctx, view_attrs(instance))
    assert {:ok, {fetched, _, _, _}} = Views.fetch_for_preview(ctx, view.id)
    assert fetched.id == view.id
  end

  test "fetch_for_preview/2 is accessible to operators", %{
    admin_ctx: admin_ctx,
    operator_ctx: op_ctx,
    instance: instance
  } do
    {:ok, view} = Views.create(admin_ctx, view_attrs(instance))
    assert {:ok, {_, _, _, _}} = Views.fetch_for_preview(op_ctx, view.id)
  end

  test "fetch_for_preview/2 rejects unauthenticated context", %{
    admin_ctx: ctx,
    instance: instance
  } do
    {:ok, view} = Views.create(ctx, view_attrs(instance))
    anon_ctx = %Contexla.Platform.Identity.UserContext{}
    assert {:error, :unauthorized} = Views.fetch_for_preview(anon_ctx, view.id)
  end

  # ---------------------------------------------------------------------------
  # BundleRegistry integration
  # ---------------------------------------------------------------------------

  test "list_view_definitions returns [] for apps without views" do
    assert {:error, :not_found} =
             Contexla.Platform.BundleRegistry.list_view_definitions("com.example.nonexistent")
  end

  test "list_view_definitions returns definitions for the test application" do
    assert {:ok, defs} =
             Contexla.Platform.BundleRegistry.list_view_definitions(@app_id)

    ids = Enum.map(defs, & &1.id)
    assert @view_def_id in ids
    assert @auth_view_def_id in ids
  end

  test "omitted allowPublic defaults to false" do
    {:ok, defs} = Contexla.Platform.BundleRegistry.list_view_definitions(@app_id)
    auth_def = Enum.find(defs, &(&1.id == @auth_view_def_id))
    assert auth_def.allow_public == false
  end
end
