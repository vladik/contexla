defmodule Contexla.Platform.Web.Views.IndexLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Views
  alias Contexla.Platform.Applications
  alias Contexla.Platform.BundleRegistry

  @impl true
  def mount(_params, _session, socket) do
    ctx = socket.assigns.current_user_context

    {:ok, views} = Views.list(ctx)
    all_instances = Applications.list_instances(ctx)
    instances_by_id = Map.new(all_instances, &{&1.id, &1})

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
     |> assign(:instances_by_id, instances_by_id)
     |> assign(:definitions_by_app, definitions_by_app)
     |> assign(:views_empty, views == [])
     |> assign(:duplicate_id, nil)
     |> assign(:duplicate_slug_error, nil)
     |> stream(:views, views)}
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
  def handle_event("duplicate_start", %{"id" => id}, socket) do
    {:noreply, assign(socket, duplicate_id: id, duplicate_slug_error: nil)}
  end

  @impl true
  def handle_event("duplicate_cancel", _params, socket) do
    {:noreply, assign(socket, duplicate_id: nil, duplicate_slug_error: nil)}
  end

  @impl true
  def handle_event("duplicate_confirm", %{"view_id" => id, "slug" => slug}, socket) do
    ctx = socket.assigns.current_user_context

    case Views.duplicate(ctx, id, String.trim(slug)) do
      {:ok, copy} ->
        {:noreply,
         socket
         |> assign(duplicate_id: nil, duplicate_slug_error: nil)
         |> stream_insert(:views, copy)
         |> put_flash(:success, "View duplicated.")}

      {:error, %Ecto.Changeset{}} ->
        {:noreply,
         assign(socket,
           duplicate_slug_error: "Invalid slug — use lowercase letters, numbers and hyphens."
         )}

      {:error, :not_found} ->
        {:noreply, assign(socket, duplicate_id: nil, duplicate_slug_error: nil)}

      {:error, _} ->
        {:noreply,
         assign(socket, duplicate_slug_error: "Could not duplicate. Try a different slug.")}
    end
  end

  defp audience_bookmark(bookmarks, slug) do
    Enum.find(bookmarks, fn bm -> bm.url == "/v/#{slug}" end)
  end

  defp instance_name(instances_by_id, instance_id) do
    case Map.get(instances_by_id, instance_id) do
      nil -> instance_id
      inst -> inst.name
    end
  end

  defp definition_label(instances_by_id, definitions_by_app, view) do
    def_id = view.view_definition_id

    case Map.get(instances_by_id, view.application_instance_id) do
      %{application_id: app_id} ->
        case Map.get(Map.get(definitions_by_app, app_id, %{}), def_id) do
          nil -> def_id
          def_struct -> def_struct.label
        end

      _ ->
        def_id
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
          <div :if={@views_empty} class="py-8 text-center text-sm text-text-muted">
            No Views configured yet.
            <.link navigate={~p"/views/new"} class="ml-1 font-medium text-primary hover:underline">
              Create your first View.
            </.link>
          </div>

          <%!-- Duplicate form — outside stream so @duplicate_id assign re-renders correctly --%>
          <form
            :if={@duplicate_id}
            phx-submit="duplicate_confirm"
            class="mb-3 flex items-center gap-2 rounded-lg border border-border bg-surface-muted px-3 py-2"
          >
            <span class="text-sm text-text-muted">New URL slug:</span>
            <input type="hidden" name="view_id" value={@duplicate_id} />
            <input
              type="text"
              name="slug"
              placeholder="new-slug"
              autofocus
              class="block w-48 rounded-lg border border-border bg-surface px-3 py-1.5 text-sm text-text placeholder-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
            />
            <UIButton.button type="submit" variant="primary" size="sm">Duplicate</UIButton.button>
            <UIButton.button type="button" phx-click="duplicate_cancel" variant="ghost" size="sm">
              Cancel
            </UIButton.button>
            <span :if={@duplicate_slug_error} class="text-xs text-danger">
              {@duplicate_slug_error}
            </span>
          </form>

          <div id="views-list" phx-update="stream" class="divide-y divide-border">
            <div
              :for={{dom_id, view} <- @streams.views}
              id={dom_id}
              class="py-3 text-sm"
            >
              <div class="flex items-center justify-between gap-4">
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
                    <span>{instance_name(@instances_by_id, view.application_instance_id)}</span>
                    <span class="mx-1">—</span>
                    <span>{definition_label(@instances_by_id, @definitions_by_app, view)}</span>
                  </div>
                </div>
                <div class="flex shrink-0 items-center gap-1">
                  <%!-- Bookmark the published audience URL (/v/:slug), not the management screen --%>
                  <%= if view.published_at do %>
                    <%= if bm = audience_bookmark(@user_bookmarks, view.slug) do %>
                      <form
                        action={"/bookmarks/#{bm.id}/remove"}
                        method="post"
                        style="display:contents"
                      >
                        <input
                          type="hidden"
                          name="_csrf_token"
                          value={Phoenix.Controller.get_csrf_token()}
                        />
                        <button
                          type="submit"
                          class="grid size-7 place-items-center rounded-lg text-primary hover:bg-surface-raised"
                          title="Remove from favorites"
                        >
                          <.icon name="hero-star-solid" class="size-4" />
                        </button>
                      </form>
                    <% else %>
                      <form action="/bookmarks" method="post" style="display:contents">
                        <input
                          type="hidden"
                          name="_csrf_token"
                          value={Phoenix.Controller.get_csrf_token()}
                        />
                        <input type="hidden" name="url" value={"/v/#{view.slug}"} />
                        <input type="hidden" name="name" value={view.name} />
                        <button
                          type="submit"
                          class="grid size-7 place-items-center rounded-lg text-text-muted hover:bg-surface-raised hover:text-text"
                          title="Add to favorites"
                        >
                          <.icon name="hero-star" class="size-4" />
                        </button>
                      </form>
                    <% end %>
                  <% end %>
                  <UIButton.button
                    :if={view.published_at}
                    type="button"
                    variant="ghost"
                    size="sm"
                    onclick={"navigator.clipboard.writeText(window.location.origin + '/v/#{view.slug}'); var b = this; var t = b.textContent; b.textContent = 'Copied!'; setTimeout(function(){ b.textContent = t; }, 1500);"}
                  >
                    Copy URL
                  </UIButton.button>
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
                    type="button"
                    phx-click="duplicate_start"
                    phx-value-id={view.id}
                    variant="ghost"
                    size="sm"
                  >
                    Duplicate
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
          </div>
        </.panel>
      </.surface>
    </Layouts.app>
    """
  end
end
