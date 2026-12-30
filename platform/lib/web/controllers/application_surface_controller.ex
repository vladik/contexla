defmodule Contexla.Platform.Web.ApplicationSurfaceController do
  use Contexla.Platform.Web, :controller

  require Logger

  alias Contexla.Platform.Applications
  alias Contexla.Platform.BundleRegistry

  alias Contexla.Platform.Web.SurfaceContainerLive

  def new(conn, %{"application_id" => application_id, "surface" => path} = params) do
    with {:ok, surface} <- BundleRegistry.fetch_surface(application_id, path, :new) do
      Phoenix.LiveView.Controller.live_render(conn, SurfaceContainerLive,
        session: %{
          "surface_module_name" => to_string(surface.module),
          "surface_session" => %{
            "actor_id" => conn.assigns.current_user_context.user.id,
            "application_id" => application_id,
            "surface_params" => surface_params(params)
          },
          "instance_name" => "",
          "current_path" => conn.request_path
        }
      )
    else
      error ->
        Logger.warning(
          "Surface not found: app=#{application_id} path=#{path} reason=#{inspect(error)}"
        )

        send_resp(conn, :not_found, "Application surface not found")
    end
  end

  def show(conn, %{"instance_id" => instance_id, "surface" => path} = params) do
    ctx = conn.assigns.current_user_context

    with {:ok, instance} <- Applications.fetch_instance(ctx, instance_id),
         {:ok, surface} <- BundleRegistry.fetch_surface(instance.application_id, path, :instance) do
      Phoenix.LiveView.Controller.live_render(conn, SurfaceContainerLive,
        session: %{
          "surface_module_name" => to_string(surface.module),
          "surface_session" => %{
            "instance" => instance_session(instance, ctx.user.id),
            "surface_params" => surface_params(params)
          },
          "instance_name" => instance.name,
          "current_path" => conn.request_path
        }
      )
    else
      error ->
        Logger.warning(
          "Surface not found: instance=#{instance_id} path=#{path} reason=#{inspect(error)}"
        )

        send_resp(conn, :not_found, "Application surface not found")
    end
  end

  def show_default(conn, %{"instance_id" => instance_id} = params) do
    ctx = conn.assigns.current_user_context

    with {:ok, instance} <- Applications.fetch_instance(ctx, instance_id),
         {:ok, surface} <- BundleRegistry.fetch_default_surface(instance.application_id) do
      render_instance_surface(conn, surface, instance, ctx.user.id, params)
    else
      error ->
        Logger.warning(
          "Default surface not found: instance=#{instance_id} reason=#{inspect(error)}"
        )

        send_resp(conn, :not_found, "Application surface not found")
    end
  end

  defp render_instance_surface(conn, surface, instance, actor_id, params) do
    Phoenix.LiveView.Controller.live_render(conn, SurfaceContainerLive,
      session: %{
        "surface_module_name" => to_string(surface.module),
        "surface_session" => %{
          "instance" => instance_session(instance, actor_id),
          "surface_params" => surface_params(params)
        },
        "instance_name" => instance.name,
        "current_path" => conn.request_path
      }
    )
  end

  defp surface_params(params) do
    Map.drop(params, ["application_id", "instance_id", "surface"])
  end

  defp instance_session(instance, actor_id) do
    %{
      "id" => instance.id,
      "application_id" => instance.application_id,
      "application_version" => instance.application_version,
      "name" => instance.name,
      "description" => instance.description,
      "status" => to_string(instance.status),
      "config" => instance.config,
      "actor_id" => actor_id
    }
  end
end
