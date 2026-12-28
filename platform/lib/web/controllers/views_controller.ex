defmodule Contexla.Platform.Web.ViewsController do
  use Contexla.Platform.Web, :controller

  alias Contexla.Platform.Views
  alias Contexla.Platform.Identity.{User, UserContext}

  @doc "Audience presentation: GET /v/:slug"
  def show(conn, %{"slug" => slug}) do
    ctx = conn.assigns[:current_user_context]

    result =
      case ctx do
        %UserContext{user: %User{deactivated_at: da}} when not is_nil(da) ->
          Views.fetch_for_public_audience(slug)

        %UserContext{user: %User{must_change_password: true}} ->
          Views.fetch_for_public_audience(slug)

        %UserContext{user: %User{}} ->
          Views.fetch_for_authenticated_audience(ctx, slug)

        _ ->
          Views.fetch_for_public_audience(slug)
      end

    conn = audience_headers(conn)

    case result do
      {:ok, {view, _instance, definition, presentation}} ->
        conn
        |> assign(:page_title, view.name)
        |> render(:show,
          view_id: view.id,
          view_name: view.name,
          access_mode: view.access_mode,
          definition: definition,
          presentation: presentation,
          preview: false
        )

      {:error, _} ->
        conn |> put_status(:not_found) |> render(:unavailable)
    end
  end

  @doc "Authenticated preview: GET /views/:id/preview"
  def preview(conn, %{"id" => id}) do
    ctx = conn.assigns[:current_user_context]

    conn = audience_headers(conn)

    case Views.fetch_for_preview(ctx, id) do
      {:ok, {view, _instance, definition, presentation}} ->
        conn
        |> assign(:page_title, "Preview — #{view.name}")
        |> render(:show,
          view_id: view.id,
          view_name: view.name,
          access_mode: view.access_mode,
          definition: definition,
          presentation: presentation,
          preview: true
        )

      {:error, :unauthorized} ->
        conn |> put_status(:forbidden) |> render(:unavailable)

      {:error, _} ->
        conn |> put_status(:not_found) |> render(:unavailable)
    end
  end

  defp audience_headers(conn) do
    conn
    |> assign(:root_shell, :public)
    |> put_resp_header("cache-control", "no-store, private")
    |> put_resp_header("x-robots-tag", "noindex")
  end
end
