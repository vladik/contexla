defmodule Contexla.Platform.Test.Web.Controllers.ViewsControllerTest do
  use Contexla.Platform.Test.Support.ConnCase, async: true

  alias Contexla.Platform.Views
  alias Contexla.Platform.Applications
  alias Contexla.Platform.Repo

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  @app_id "com.contexla.test.application"
  @view_def_id "test_view"

  setup %{conn: conn} do
    admin = admin_fixture()
    operator = user_fixture()

    admin_ctx = Contexla.Platform.Identity.UserContext.for_user(admin)

    {:ok, instance} =
      Applications.create_instance(admin_ctx, %{
        "application_id" => @app_id,
        "name" => "Controller Test Instance",
        "config" => %{}
      })

    active_instance =
      instance |> Ecto.Changeset.change(status: :active) |> Repo.update!()

    admin_conn = log_in_user(conn, admin)
    operator_conn = log_in_user(conn, operator)

    %{
      admin_conn: admin_conn,
      operator_conn: operator_conn,
      admin_ctx: admin_ctx,
      instance: active_instance
    }
  end

  defp create_public_view(ctx, instance, slug \\ "public-view") do
    {:ok, view} =
      Views.create(ctx, %{
        "application_instance_id" => instance.id,
        "view_definition_id" => @view_def_id,
        "name" => "Public Status Page",
        "slug" => slug,
        "config" => %{},
        "access_mode" => "public"
      })

    {:ok, published} = Views.publish(ctx, view.id)
    published
  end

  defp create_authenticated_view(ctx, instance, slug \\ "auth-view") do
    {:ok, view} =
      Views.create(ctx, %{
        "application_instance_id" => instance.id,
        "view_definition_id" => @view_def_id,
        "name" => "Authenticated View",
        "slug" => slug,
        "config" => %{},
        "access_mode" => "authenticated"
      })

    {:ok, published} = Views.publish(ctx, view.id)
    published
  end

  # ---------------------------------------------------------------------------
  # GET /v/:slug — audience
  # ---------------------------------------------------------------------------

  test "anonymous request renders a published public view", %{
    conn: conn,
    admin_ctx: ctx,
    instance: instance
  } do
    view = create_public_view(ctx, instance)
    response = get(conn, "/v/#{view.slug}")
    assert response.status == 200
    assert get_resp_header(response, "cache-control") == ["no-store, private"]
    assert get_resp_header(response, "x-robots-tag") == ["noindex"]
  end

  test "anonymous request to authenticated view returns 404", %{
    conn: conn,
    admin_ctx: ctx,
    instance: instance
  } do
    view = create_authenticated_view(ctx, instance)
    response = get(conn, "/v/#{view.slug}")
    assert response.status == 404
  end

  test "anonymous request to unpublished view returns 404", %{
    conn: conn,
    admin_ctx: ctx,
    instance: instance
  } do
    {:ok, view} =
      Views.create(ctx, %{
        "application_instance_id" => instance.id,
        "view_definition_id" => @view_def_id,
        "name" => "Unpublished",
        "slug" => "unpublished-view",
        "config" => %{},
        "access_mode" => "public"
      })

    response = get(conn, "/v/#{view.slug}")
    assert response.status == 404
  end

  test "authenticated request renders a published authenticated view", %{
    operator_conn: conn,
    admin_ctx: ctx,
    instance: instance
  } do
    view = create_authenticated_view(ctx, instance)
    response = get(conn, "/v/#{view.slug}")
    assert response.status == 200
  end

  test "authenticated request also renders a published public view", %{
    operator_conn: conn,
    admin_ctx: ctx,
    instance: instance
  } do
    view = create_public_view(ctx, instance, "public-view-2")
    response = get(conn, "/v/#{view.slug}")
    assert response.status == 200
  end

  test "unknown slug returns 404", %{conn: conn} do
    response = get(conn, "/v/no-such-view")
    assert response.status == 404
  end

  test "audience response sets no-store cache headers", %{
    conn: conn,
    admin_ctx: ctx,
    instance: instance
  } do
    view = create_public_view(ctx, instance, "cache-test-view")
    response = get(conn, "/v/#{view.slug}")
    assert get_resp_header(response, "cache-control") == ["no-store, private"]
    assert get_resp_header(response, "x-robots-tag") == ["noindex"]
  end

  # ---------------------------------------------------------------------------
  # GET /views/:id/preview — preview
  # ---------------------------------------------------------------------------

  test "preview requires authentication — anonymous is redirected", %{
    conn: conn,
    admin_ctx: ctx,
    instance: instance
  } do
    {:ok, view} =
      Views.create(ctx, %{
        "application_instance_id" => instance.id,
        "view_definition_id" => @view_def_id,
        "name" => "Preview View",
        "slug" => "preview-view",
        "config" => %{},
        "access_mode" => "authenticated"
      })

    response = get(conn, "/views/#{view.id}/preview")
    assert response.status in [302, 401]
  end

  test "preview renders for authenticated operator", %{
    operator_conn: conn,
    admin_ctx: ctx,
    instance: instance
  } do
    {:ok, view} =
      Views.create(ctx, %{
        "application_instance_id" => instance.id,
        "view_definition_id" => @view_def_id,
        "name" => "Preview Test",
        "slug" => "preview-test-view",
        "config" => %{},
        "access_mode" => "authenticated"
      })

    response = get(conn, "/views/#{view.id}/preview")
    assert response.status == 200
    assert get_resp_header(response, "cache-control") == ["no-store, private"]
    assert get_resp_header(response, "x-robots-tag") == ["noindex"]
  end

  test "preview works for unpublished views", %{
    admin_conn: conn,
    admin_ctx: ctx,
    instance: instance
  } do
    {:ok, view} =
      Views.create(ctx, %{
        "application_instance_id" => instance.id,
        "view_definition_id" => @view_def_id,
        "name" => "Unpublished Preview",
        "slug" => "unpublished-preview",
        "config" => %{},
        "access_mode" => "authenticated"
      })

    response = get(conn, "/views/#{view.id}/preview")
    assert response.status == 200
  end
end
