defmodule Contexla.Platform.Web.Views.IndexLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Views
  alias Contexla.Platform.BundleRegistry

  @impl true
  def mount(_params, _session, socket) do
    ctx = socket.assigns.current_user_context

    {:ok, views} = Views.list(ctx)

    definitions_by_app =
      BundleRegistry.applications()
      |> Map.new(fn app_def ->
        {app_def.id, Map.new(app_def.views, &{&1.id, &1})}
      end)

    {:ok,
     socket
     |> assign(:page_title, "Views")
     |> assign(:breadcrumbs, [%{label: "Views", href: nil}])
     |> assign(:is_admin, ctx.role == :admin)
     |> stream(:views, views)
     |> assign(:definitions_by_app, definitions_by_app)}
  end

  @impl true
  def handle_event("delete", %{"id" => id}, socket) do
    ctx = socket.assigns.current_user_context

    case Views.delete(ctx, id) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(:success, "View deleted.")
         |> stream_delete(:views, %{id: id})}

      {:error, :unauthorized} ->
        {:noreply, put_flash(socket, :error, "Only administrators can delete Views.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not delete view.")}
    end
  end

  @impl true
  def handle_event("unpublish", %{"id" => id}, socket) do
    ctx = socket.assigns.current_user_context

    case Views.unpublish(ctx, id) do
      {:ok, updated} ->
        {:noreply,
         socket
         |> put_flash(:success, "View unpublished.")
         |> stream_insert(:views, updated)}

      {:error, :unauthorized} ->
        {:noreply, put_flash(socket, :error, "Only administrators can unpublish Views.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not unpublish view.")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user_context={@current_user_context}
      current_path={@current_path}
      instances={@navigation_instances}
    >
      <.surface flash={assigns[:flash]}>
        <:header>
          <.header id="views-index-header" icon="hero-presentation-chart-line">
            Views
            <:subtitle>Configured audience presentation views.</:subtitle>
            <:actions>
              <UIButton.button navigate={~p"/views/new"} variant="primary" size="sm">
                Create View
              </UIButton.button>
            </:actions>
          </.header>
        </:header>

        <.panel>
          <div :if={Enum.empty?(@streams.views)} class="py-8 text-center text-sm text-text-muted">
            No Views configured yet.
            <.link navigate={~p"/views/new"} class="ml-1 font-medium text-primary hover:underline">
              Create your first View.
            </.link>
          </div>

          <div id="views-list" phx-update="stream" class="divide-y divide-border">
            <div
              :for={{dom_id, view} <- @streams.views}
              id={dom_id}
              class="flex items-center justify-between gap-4 py-3 text-sm"
            >
              <div class="min-w-0 flex-1">
                <div class="flex items-center gap-2">
                  <span class="font-medium text-text">{view.name}</span>
                  <span class={[
                    "inline-flex items-center rounded-full px-2 py-0.5 text-xs font-medium",
                    if(view.published_at,
                      do: "bg-primary-subtle text-primary",
                      else: "bg-surface-raised text-text-muted"
                    )
                  ]}>
                    {if view.published_at, do: "Published", else: "Unpublished"}
                  </span>
                  <span class="rounded bg-surface-muted px-1.5 py-0.5 text-xs text-text-muted">
                    {view.access_mode}
                  </span>
                </div>
                <div class="mt-0.5 text-xs text-text-muted">
                  <span class="font-mono">/v/{view.slug}</span>
                  <span class="mx-1.5">·</span>
                  <span>{view.view_definition_id}</span>
                </div>
              </div>
              <div class="flex shrink-0 items-center gap-1">
                <UIButton.button
                  :if={view.published_at && @is_admin}
                  type="button"
                  phx-click="unpublish"
                  phx-value-id={view.id}
                  variant="ghost"
                  size="sm"
                >
                  Unpublish
                </UIButton.button>
                <UIButton.button navigate={~p"/views/#{view.id}/edit"} variant="ghost" size="sm">
                  {if view.published_at, do: "View", else: "Edit"}
                </UIButton.button>
                <UIButton.button
                  :if={@is_admin}
                  type="button"
                  phx-click="delete"
                  phx-value-id={view.id}
                  variant="ghost"
                  size="sm"
                  class="text-danger hover:text-danger"
                >
                  Delete
                </UIButton.button>
              </div>
            </div>
          </div>
        </.panel>
      </.surface>
    </Layouts.app>
    """
  end
end
