defmodule Contexla.Platform.Web.Layouts do
  @moduledoc "Platform-owned public and authenticated layouts."
  use Contexla.Platform.Web, :html

  embed_templates "layouts/*"

  @management_prefixes ~w(/connections /notifications /settings /operations /admin /browsing /secrets)

  attr :flash, :map, required: true
  attr :current_user_context, :map, default: nil
  attr :current_path, :string, default: "/"
  attr :instances, :list, default: []
  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    {render_slot(@inner_block)}
    <.agent_workspace
      :if={@current_user_context}
      current_user_context={@current_user_context}
      current_path={@current_path}
      instances={@instances}
    />
    <Contexla.UI.Kit.Toast.toast flash={@flash} id="platform-toast-group" />
    """
  end

  @doc "Renders the platform-owned authenticated shell."
  attr :current_user_context, :map, required: true
  attr :current_path, :string, default: "/"
  attr :current_url, :string, default: "/"
  attr :bookmark_mode, :atom, default: :client
  attr :user_bookmarks, :list, default: []
  attr :page_title, :string, default: ""
  attr :bookmark_popup_open, :boolean, default: false
  attr :breadcrumbs, :list, default: []
  slot :inner_block, required: true

  def platform_shell(assigns) do
    ~H"""
    <div
      id="contexla-platform-shell"
      class="relative flex h-dvh min-h-dvh overflow-hidden bg-bg text-text"
    >
      <button
        id="app-sidebar-backdrop"
        type="button"
        data-mobile-sidebar-close
        class="fixed inset-0 z-40 hidden bg-[#0F1330]/45 backdrop-blur-[2px] md:hidden"
        aria-label="Close navigation"
      />
      <aside id="app-sidebar" class="shell-sidebar h-dvh" data-sidebar-root>
        <div class="flex shrink-0 items-center gap-1 px-2.5 py-2.5" data-sidebar-header>
          <a
            href="/"
            data-sidebar-row
            data-tooltip="Contexla — Content Integration and Automation Platform"
            data-tooltip-position="side"
            class="flex min-w-0 flex-1 items-center gap-2 rounded-xl px-1.5 py-1 transition-colors hover:bg-surface"
          >
            <.brand_mark class="size-7 shrink-0" />
            <span data-sidebar-expanded class="min-w-0 flex-1">
              <strong class="block truncate text-xs font-semibold leading-tight text-text">Contexla</strong>
              <span class="block truncate text-[10px] leading-tight text-text-muted">
                Content automation
              </span>
            </span>
          </a>
          <button
            type="button"
            data-sidebar-collapse
            data-tooltip="Collapse navigation"
            data-tooltip-position="side"
            class="hidden size-7 shrink-0 place-items-center rounded-lg text-text-muted transition-colors hover:bg-surface hover:text-primary md:grid"
            aria-label="Collapse navigation"
            aria-expanded="true"
          >
            <span data-sidebar-collapse-icon><.icon name="hero-chevron-left" class="size-3.5" /></span>
            <span data-sidebar-expand-icon><.icon name="hero-chevron-right" class="size-3.5" /></span>
          </button>
          <button
            type="button"
            data-mobile-sidebar-close
            class="grid size-7 shrink-0 place-items-center rounded-lg text-text-muted transition-colors hover:bg-surface hover:text-primary md:hidden"
            aria-label="Close navigation"
          >
            <.icon name="hero-x-mark" class="size-4" />
          </button>
        </div>

        <nav
          class="min-w-0 flex-1 overflow-x-hidden overflow-y-auto pb-2"
          aria-label="Platform navigation"
        >
          <%!-- Favorites trigger: open/close is pure JS (installSidebarFlyouts).
               No phx-click here — bookmark events all go to BookmarksComponent. --%>
          <button
            type="button"
            data-sidebar-row
            data-sidebar-flyout-toggle="favorites"
            data-tooltip="Favorites"
            data-tooltip-position="side"
            aria-expanded="false"
            aria-controls="sidebar-flyout-favorites"
            class={nav_item_class(favorites_active?(@user_bookmarks, @current_url))}
          >
            <.icon name="hero-star" class="size-4 shrink-0" />
            <span data-sidebar-expanded class="min-w-0 flex-1 truncate">Favorites</span>
          </button>

          <p
            class="px-4 pb-1 pt-3 text-[9px] font-semibold uppercase tracking-[0.18em] text-text-muted"
            data-sidebar-expanded
          >
            Platform
          </p>

          <a
            href="/"
            data-sidebar-row
            data-tooltip="Home"
            data-tooltip-position="side"
            aria-current={if @current_path == "/", do: "page"}
            class={nav_item_class(@current_path == "/")}
          >
            <.icon name="hero-home" class="size-4 shrink-0" />
            <span data-sidebar-expanded class="min-w-0 flex-1 truncate">Home</span>
          </a>

          <a
            href="/applications"
            data-sidebar-row
            data-tooltip="Applications"
            data-tooltip-position="side"
            aria-current={if applications_active?(@current_path), do: "page"}
            class={nav_item_class(applications_active?(@current_path))}
          >
            <.icon name="hero-squares-2x2" class="size-4 shrink-0" />
            <span data-sidebar-expanded class="min-w-0 flex-1 truncate">Applications</span>
          </a>

          <a
            href="/views"
            data-sidebar-row
            data-tooltip="Views"
            data-tooltip-position="side"
            aria-current={if String.starts_with?(@current_path, "/views"), do: "page"}
            class={nav_item_class(String.starts_with?(@current_path, "/views"))}
          >
            <.icon name="hero-presentation-chart-line" class="size-4 shrink-0" />
            <span data-sidebar-expanded class="min-w-0 flex-1 truncate">Views</span>
          </a>

          <a
            href="/agent"
            data-sidebar-row
            data-tooltip="Agent"
            data-tooltip-position="side"
            aria-current={if String.starts_with?(@current_path, "/agent"), do: "page"}
            class={nav_item_class(String.starts_with?(@current_path, "/agent"))}
          >
            <.icon name="hero-sparkles" class="size-4 shrink-0" />
            <span data-sidebar-expanded class="min-w-0 flex-1 truncate">Agent</span>
          </a>

          <a
            href="/approvals"
            data-sidebar-row
            data-tooltip="Approvals"
            data-tooltip-position="side"
            aria-current={if @current_path == "/approvals", do: "page"}
            class={nav_item_class(@current_path == "/approvals")}
          >
            <.icon name="hero-check-circle" class="size-4 shrink-0" />
            <span data-sidebar-expanded class="min-w-0 flex-1 truncate">Approvals</span>
          </a>

          <a
            href="/activities"
            data-sidebar-row
            data-tooltip="Activity"
            data-tooltip-position="side"
            aria-current={if String.starts_with?(@current_path, "/activities"), do: "page"}
            class={nav_item_class(String.starts_with?(@current_path, "/activities"))}
          >
            <.icon name="hero-queue-list" class="size-4 shrink-0" />
            <span data-sidebar-expanded class="min-w-0 flex-1 truncate">Activity</span>
          </a>

          <button
            type="button"
            data-sidebar-row
            data-sidebar-flyout-toggle="management"
            data-tooltip="Management"
            data-tooltip-position="side"
            aria-expanded="false"
            aria-controls="sidebar-flyout-management"
            class={nav_item_class(management_active?(@current_path))}
          >
            <.icon name="hero-wrench-screwdriver" class="size-4 shrink-0" />
            <span data-sidebar-expanded class="min-w-0 flex-1 truncate">Management</span>
            <span data-sidebar-expanded class="ml-auto shrink-0 text-text-muted">
              <.icon name="hero-chevron-right" class="size-3" />
            </span>
          </button>
        </nav>

        <div class="shrink-0 border-t border-border px-3 py-2">
          <div class="flex items-center gap-2" data-sidebar-footer>
            <a
              href={~p"/users/settings"}
              data-tooltip={@current_user_context.user.email}
              data-tooltip-position="side"
              class="flex min-w-0 flex-1 items-center gap-2"
            >
              <span class="grid size-7 shrink-0 place-items-center rounded-lg bg-surface text-xs font-semibold text-text-muted">
                {@current_user_context.user.email |> String.first() |> String.upcase()}
              </span>
              <span
                data-sidebar-expanded
                class="min-w-0 flex-1 truncate text-xs font-medium text-text"
              >
                {@current_user_context.user.email}
              </span>
            </a>

            <details data-sidebar-expanded data-theme-menu class="group relative shrink-0">
              <summary
                class="grid size-7 list-none place-items-center rounded-lg text-text-muted transition-colors hover:bg-surface hover:text-text [&::-webkit-details-marker]:hidden"
                aria-label="Color theme"
                data-tooltip="Color theme"
                data-tooltip-position="side"
              >
                <.icon name="hero-swatch" class="size-3.5" />
              </summary>
              <div class="absolute bottom-full end-2 z-50 mb-2 min-w-32 overflow-hidden rounded-xl border border-border bg-surface p-1.5 shadow-xl">
                <button
                  type="button"
                  data-theme-choice="light"
                  class="flex w-full items-center gap-2 rounded-lg px-2.5 py-2 text-xs font-medium text-text-muted hover:bg-surface-raised hover:text-text"
                >
                  <.icon name="hero-sun" class="size-3.5" /> Light
                </button>
                <button
                  type="button"
                  data-theme-choice="dark"
                  class="flex w-full items-center gap-2 rounded-lg px-2.5 py-2 text-xs font-medium text-text-muted hover:bg-surface-raised hover:text-text"
                >
                  <.icon name="hero-moon" class="size-3.5" /> Dark
                </button>
              </div>
            </details>

            <.link
              href={~p"/users/log-out"}
              method="delete"
              data-tooltip="Log out"
              data-tooltip-position="side"
              class="grid size-7 shrink-0 place-items-center rounded-lg text-text-muted transition-colors hover:bg-surface hover:text-red-600"
            >
              <.icon name="hero-arrow-right-start-on-rectangle" class="size-3.5" />
            </.link>
          </div>
        </div>
      </aside>

      <%!-- Favorites flyout panel --%>
      <div
        id="sidebar-flyout-favorites"
        data-sidebar-flyout="favorites"
        class="fixed inset-y-0 z-50 w-64 overflow-y-auto border-r border-border bg-surface shadow-xl hidden"
        aria-label="Favorites"
        aria-hidden="true"
        inert
      >
        <div class="flex h-14 shrink-0 items-center justify-between border-b border-border px-4">
          <span class="text-sm font-semibold text-text">Favorites</span>
          <button
            type="button"
            data-sidebar-flyout-close
            class="grid size-7 place-items-center rounded-lg text-text-muted transition-colors hover:bg-surface-raised hover:text-text"
            aria-label="Close favorites panel"
          >
            <.icon name="hero-x-mark" class="size-4" />
          </button>
        </div>

        <div :if={@user_bookmarks == []} class="p-4 text-sm text-text-muted">
          No favorites yet. Click ★ on any page to save it here.
        </div>

        <div :if={@user_bookmarks != []}>
          <div class="border-b border-border p-2">
            <input
              type="text"
              data-favorites-search
              placeholder="Search favorites…"
              class="w-full rounded-lg border border-border bg-bg px-3 py-1.5 text-xs text-text placeholder:text-text-muted focus:border-primary focus:outline-none"
            />
          </div>
          <nav class="p-2" aria-label="Favorites navigation">
            <div
              :for={{bm, idx} <- Enum.with_index(@user_bookmarks)}
              data-favorite-name={bm.name}
            >
              <div class="group flex items-center gap-1 rounded-lg px-2 py-1 hover:bg-surface-raised">
                <a
                  href={bm.url}
                  class={[
                    "flex min-w-0 flex-1 items-center gap-2 text-xs",
                    if(bm.url == @current_url,
                      do: "font-medium text-primary",
                      else: "text-text-muted hover:text-text"
                    )
                  ]}
                >
                  <.icon name="hero-star-solid" class="size-3.5 shrink-0 text-primary/60" />
                  <span class="min-w-0 truncate">{bm.name}</span>
                </a>
                <div class="hidden shrink-0 items-center gap-0.5 group-hover:flex">
                  <%!-- Move up --%>
                  <button
                    :if={@bookmark_mode == :server and idx > 0}
                    phx-click="move_bookmark_up"
                    phx-value-id={bm.id}
                    class="grid size-5 place-items-center rounded text-text-muted hover:bg-surface hover:text-text"
                    title="Move up"
                  >
                    <.icon name="hero-chevron-up" class="size-3" />
                  </button>
                  <form
                    :if={@bookmark_mode == :client and idx > 0}
                    action={"/bookmarks/#{bm.id}/move"}
                    method="post"
                    style="display:contents"
                  >
                    <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
                    <input type="hidden" name="direction" value="up" />
                    <button
                      type="submit"
                      class="grid size-5 place-items-center rounded text-text-muted hover:bg-surface hover:text-text"
                      title="Move up"
                    >
                      <.icon name="hero-chevron-up" class="size-3" />
                    </button>
                  </form>
                  <%!-- Move down --%>
                  <button
                    :if={@bookmark_mode == :server and idx < length(@user_bookmarks) - 1}
                    phx-click="move_bookmark_down"
                    phx-value-id={bm.id}
                    class="grid size-5 place-items-center rounded text-text-muted hover:bg-surface hover:text-text"
                    title="Move down"
                  >
                    <.icon name="hero-chevron-down" class="size-3" />
                  </button>
                  <form
                    :if={@bookmark_mode == :client and idx < length(@user_bookmarks) - 1}
                    action={"/bookmarks/#{bm.id}/move"}
                    method="post"
                    style="display:contents"
                  >
                    <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
                    <input type="hidden" name="direction" value="down" />
                    <button
                      type="submit"
                      class="grid size-5 place-items-center rounded text-text-muted hover:bg-surface hover:text-text"
                      title="Move down"
                    >
                      <.icon name="hero-chevron-down" class="size-3" />
                    </button>
                  </form>
                  <%!-- Rename toggle — JS.toggle works in both modes --%>
                  <button
                    phx-click={JS.toggle(to: "#rename-bm-#{bm.id}")}
                    class="grid size-5 place-items-center rounded text-text-muted hover:bg-surface hover:text-text"
                    title="Rename"
                  >
                    <.icon name="hero-pencil" class="size-3" />
                  </button>
                  <%!-- Remove --%>
                  <button
                    :if={@bookmark_mode == :server}
                    phx-click="remove_bookmark"
                    phx-value-id={bm.id}
                    class="grid size-5 place-items-center rounded text-text-muted hover:bg-surface hover:text-red-500"
                    title="Remove"
                  >
                    <.icon name="hero-trash" class="size-3" />
                  </button>
                  <form
                    :if={@bookmark_mode == :client}
                    action={"/bookmarks/#{bm.id}/remove"}
                    method="post"
                    style="display:contents"
                  >
                    <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
                    <button
                      type="submit"
                      class="grid size-5 place-items-center rounded text-text-muted hover:bg-surface hover:text-red-500"
                      title="Remove"
                    >
                      <.icon name="hero-trash" class="size-3" />
                    </button>
                  </form>
                </div>
              </div>
              <form
                :if={@bookmark_mode == :server}
                id={"rename-bm-#{bm.id}"}
                class="hidden px-2 pb-1"
                phx-submit="rename_bookmark"
              >
                <input type="hidden" name="bookmark_id" value={bm.id} />
                <div class="flex gap-1">
                  <input
                    name="name"
                    value={bm.name}
                    class="min-w-0 flex-1 rounded border border-border bg-bg px-2 py-1 text-xs text-text focus:border-primary focus:outline-none"
                    required
                  />
                  <button type="submit" class="rounded bg-primary px-2 py-1 text-[10px] font-medium text-white">
                    Save
                  </button>
                </div>
              </form>
              <form
                :if={@bookmark_mode == :client}
                id={"rename-bm-#{bm.id}"}
                class="hidden px-2 pb-1"
                action={"/bookmarks/#{bm.id}/rename"}
                method="post"
              >
                <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
                <div class="flex gap-1">
                  <input
                    name="name"
                    value={bm.name}
                    class="min-w-0 flex-1 rounded border border-border bg-bg px-2 py-1 text-xs text-text focus:border-primary focus:outline-none"
                    required
                  />
                  <button type="submit" class="rounded bg-primary px-2 py-1 text-[10px] font-medium text-white">
                    Save
                  </button>
                </div>
              </form>
            </div>
          </nav>
        </div>
      </div>

      <%!-- Management flyout panel --%>
      <div
        id="sidebar-flyout-management"
        data-sidebar-flyout="management"
        class="fixed inset-y-0 z-50 w-56 overflow-y-auto border-r border-border bg-surface shadow-xl hidden"
        aria-label="Management"
        aria-hidden="true"
        inert
      >
        <div class="flex h-14 shrink-0 items-center justify-between border-b border-border px-4">
          <span class="text-sm font-semibold text-text">Management</span>
          <button
            type="button"
            data-sidebar-flyout-close
            class="grid size-7 place-items-center rounded-lg text-text-muted transition-colors hover:bg-surface-raised hover:text-text"
            aria-label="Close management panel"
          >
            <.icon name="hero-x-mark" class="size-4" />
          </button>
        </div>
        <nav class="p-2" aria-label="Management navigation">
          <p class="px-2.5 pb-1 pt-2 text-[9px] font-semibold uppercase tracking-[0.18em] text-text-muted">
            Resources
          </p>
          <a
            href="/connections"
            class={flyout_item_class(String.starts_with?(@current_path, "/connections"))}
          >
            <.icon name="hero-link" class="size-4 shrink-0" />
            Connections
          </a>
          <a
            :if={@current_user_context.role == :admin}
            href="/secrets"
            class={flyout_item_class(String.starts_with?(@current_path, "/secrets"))}
          >
            <.icon name="hero-key" class="size-4 shrink-0" />
            Secrets
          </a>
          <a
            :if={@current_user_context.role == :admin}
            href="/browsing/browser-profiles"
            class={flyout_item_class(String.starts_with?(@current_path, "/browsing"))}
          >
            <.icon name="hero-globe-alt" class="size-4 shrink-0" />
            Browsing
          </a>
          <a
            href="/notifications"
            class={flyout_item_class(String.starts_with?(@current_path, "/notifications"))}
          >
            <.icon name="hero-bell" class="size-4 shrink-0" />
            Notifications
          </a>

          <div :if={@current_user_context.role == :admin}>
            <p class="px-2.5 pb-1 pt-3 text-[9px] font-semibold uppercase tracking-[0.18em] text-text-muted">
              Administration
            </p>
            <a
              href="/admin/users"
              class={flyout_item_class(String.starts_with?(@current_path, "/admin/users"))}
            >
              <.icon name="hero-users" class="size-4 shrink-0" />
              Users
            </a>
            <a
              href="/operations"
              class={flyout_item_class(String.starts_with?(@current_path, "/operations"))}
            >
              <.icon name="hero-command-line" class="size-4 shrink-0" />
              Operations
            </a>
            <a
              href="/admin/jobs"
              class={flyout_item_class(String.starts_with?(@current_path, "/admin/jobs"))}
            >
              <.icon name="hero-queue-list" class="size-4 shrink-0" />
              Job Queue
            </a>
            <a
              href="/settings"
              class={flyout_item_class(@current_path == "/settings")}
            >
              <.icon name="hero-cog-6-tooth" class="size-4 shrink-0" />
              Platform Settings
            </a>
          </div>
        </nav>
      </div>
      <button
        id="sidebar-flyout-backdrop"
        type="button"
        data-sidebar-flyout-close
        class="fixed inset-0 z-40 hidden"
        aria-label="Close panel"
      />

      <main class="flex min-w-0 flex-1 flex-col overflow-hidden bg-bg">
        <header class="flex h-14 shrink-0 items-center gap-2 border-b border-border bg-surface px-3 sm:px-4">
          <button
            type="button"
            data-mobile-sidebar-open
            class="grid size-9 shrink-0 place-items-center rounded-xl text-text-muted transition-colors hover:bg-surface-raised hover:text-text md:hidden"
            aria-label="Open navigation"
            aria-controls="app-sidebar"
            aria-expanded="false"
          >
            <.icon name="hero-bars-3" class="size-5" />
          </button>
          <a href="/" class="flex items-center gap-2 md:hidden">
            <.brand_mark class="size-7" />
            <strong class="text-sm">Contexla</strong>
          </a>
          <nav
            aria-label="Breadcrumb"
            class="hidden min-w-0 flex-1 items-center gap-1.5 text-sm md:flex"
          >
            <a
              href="/"
              class="shrink-0 text-text-muted transition-colors hover:text-text"
              aria-label="Home"
            >
              <.icon name="hero-home" class="size-4" />
            </a>
            <%= for {item, index} <- Enum.with_index(@breadcrumbs) do %>
              <span class="shrink-0 text-border-strong">/</span>
              <a
                :if={item.href && index < length(@breadcrumbs) - 1}
                href={item.href}
                class="max-w-52 shrink-0 truncate text-text-muted transition-colors hover:text-text"
              >
                {item.label}
              </a>
              <span
                :if={!item.href || index == length(@breadcrumbs) - 1}
                class="truncate font-medium text-text"
                aria-current="page"
              >
                {item.label}
              </span>
            <% end %>
          </nav>
          <div class="min-w-0 flex-1 md:hidden" />

          <%!-- Bookmark toggle — shown on eligible pages.
               Server mode: phx-click events (LiveView pages after WS connect).
               Client mode: JS.toggle popup + HTTP form POSTs (surface LV pages). --%>
          <% bm = find_bookmark(@user_bookmarks, @current_url) %>
          <div :if={bookmarkable?(@current_path)} class="relative shrink-0">
            <%= if @bookmark_mode == :server do %>
              <button
                :if={bm == nil}
                type="button"
                phx-click="show_bookmark_popup"
                class="grid size-9 place-items-center rounded-xl text-text-muted transition-colors hover:bg-surface-raised"
                aria-label="Add to favorites"
                data-tooltip="Add to favorites"
              >
                <.icon name="hero-star" class="size-5" />
              </button>
              <button
                :if={bm}
                type="button"
                phx-click="remove_bookmark"
                phx-value-id={bm && bm.id}
                class="grid size-9 place-items-center rounded-xl text-primary transition-colors hover:bg-surface-raised"
                aria-label="Remove bookmark"
                data-tooltip="Remove bookmark"
              >
                <.icon name="hero-star-solid" class="size-5" />
              </button>
              <div
                :if={@bookmark_popup_open}
                id="bookmark-popup"
                class="absolute right-0 top-full z-50 mt-1 w-64 rounded-xl border border-border bg-surface p-3 shadow-xl"
              >
                <form phx-submit="add_bookmark">
                  <input type="hidden" name="url" value={@current_url} />
                  <p class="mb-2 text-xs font-semibold text-text">Add to favorites</p>
                  <input
                    id="bookmark-name-input"
                    name="name"
                    value={@page_title}
                    class="w-full rounded-lg border border-border bg-bg px-3 py-2 text-sm text-text placeholder:text-text-muted focus:border-primary focus:outline-none"
                    placeholder="Name…"
                    required
                    autofocus
                  />
                  <div class="mt-2 flex justify-end gap-2">
                    <button
                      type="button"
                      phx-click="close_bookmark_popup"
                      class="rounded-lg px-3 py-1.5 text-xs text-text-muted hover:text-text"
                    >
                      Cancel
                    </button>
                    <button
                      type="submit"
                      class="rounded-lg bg-primary px-3 py-1.5 text-xs font-medium text-white hover:bg-primary/90"
                    >
                      Save
                    </button>
                  </div>
                </form>
              </div>
            <% else %>
              <%!-- Client mode: JS.toggle popup, HTTP form mutations --%>
              <button
                :if={bm == nil}
                type="button"
                phx-click={JS.toggle(to: "#bookmark-popup-client")}
                class="grid size-9 place-items-center rounded-xl text-text-muted transition-colors hover:bg-surface-raised"
                aria-label="Add to favorites"
                data-tooltip="Add to favorites"
              >
                <.icon name="hero-star" class="size-5" />
              </button>
              <form :if={bm} action={"/bookmarks/#{bm && bm.id}/remove"} method="post" style="display:contents">
                <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
                <button
                  type="submit"
                  class="grid size-9 place-items-center rounded-xl text-primary transition-colors hover:bg-surface-raised"
                  aria-label="Remove bookmark"
                  data-tooltip="Remove bookmark"
                >
                  <.icon name="hero-star-solid" class="size-5" />
                </button>
              </form>
              <div
                id="bookmark-popup-client"
                style="display:none"
                class="absolute right-0 top-full z-50 mt-1 w-64 rounded-xl border border-border bg-surface p-3 shadow-xl"
              >
                <form action="/bookmarks" method="post">
                  <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
                  <input type="hidden" name="url" value={@current_url} />
                  <p class="mb-2 text-xs font-semibold text-text">Add to favorites</p>
                  <input
                    name="name"
                    value={@page_title}
                    class="w-full rounded-lg border border-border bg-bg px-3 py-2 text-sm text-text placeholder:text-text-muted focus:border-primary focus:outline-none"
                    placeholder="Name…"
                    required
                    autofocus
                  />
                  <div class="mt-2 flex justify-end gap-2">
                    <button
                      type="button"
                      phx-click={JS.hide(to: "#bookmark-popup-client")}
                      class="rounded-lg px-3 py-1.5 text-xs text-text-muted hover:text-text"
                    >
                      Cancel
                    </button>
                    <button
                      type="submit"
                      class="rounded-lg bg-primary px-3 py-1.5 text-xs font-medium text-white hover:bg-primary/90"
                    >
                      Save
                    </button>
                  </div>
                </form>
              </div>
            <% end %>
          </div>

          <button
            type="button"
            data-agent-workspace-toggle
            class="grid size-9 shrink-0 place-items-center rounded-xl text-text-muted transition-colors hover:bg-surface-raised hover:text-primary"
            aria-label="Open Contexla Agent"
            aria-controls="agent-workspace"
            aria-expanded="false"
          >
            <.icon name="hero-sparkles" class="size-5" />
          </button>
        </header>

        <div class="flex-1 overflow-y-auto">
          {render_slot(@inner_block)}
        </div>
      </main>
    </div>
    """
  end

  @doc "Renders the platform-owned Agent workspace shell."
  attr :current_user_context, :map, required: true
  attr :current_path, :string, default: "/"
  attr :instances, :list, default: []

  def agent_workspace(assigns) do
    assigns = assign(assigns, :context, agent_context(assigns.current_path, assigns.instances))

    ~H"""
    <aside
      id="agent-workspace"
      data-agent-workspace
      class="agent-workspace"
      aria-label="Contexla Agent"
      aria-hidden="true"
      inert
    >
      <div class="agent-workspace-inner">
        <header class="flex h-14 shrink-0 items-center gap-3 border-b border-border px-4">
          <span class="grid size-8 shrink-0 place-items-center rounded-xl bg-primary-subtle text-primary">
            <.icon name="hero-sparkles" class="size-4" />
          </span>
          <div class="min-w-0 flex-1">
            <h2 class="truncate text-sm font-semibold text-text">Contexla Agent</h2>
            <p class="truncate text-[11px] text-text-muted">AI workspace</p>
          </div>
          <button
            type="button"
            data-agent-workspace-close
            class="grid size-8 shrink-0 place-items-center rounded-lg text-text-muted transition-colors hover:bg-surface-raised hover:text-text"
            aria-label="Close Contexla Agent"
          >
            <.icon name="hero-x-mark" class="size-4" />
          </button>
        </header>

        <div class="border-b border-border bg-surface-raised/60 px-4 py-3">
          <div class="mb-1.5 flex items-center justify-between gap-2">
            <span class="text-[10px] font-semibold uppercase tracking-[0.16em] text-text-muted">
              Current context
            </span>
            <span class="rounded-full bg-surface px-2 py-0.5 text-[10px] font-medium text-text-muted">
              {@context.level}
            </span>
          </div>
          <div class="flex items-center gap-2.5">
            <span class="grid size-8 shrink-0 place-items-center rounded-lg border border-border bg-surface text-primary">
              <.icon name={@context.icon} class="size-4" />
            </span>
            <div class="min-w-0">
              <p class="truncate text-xs font-semibold text-text">{@context.title}</p>
              <p class="truncate text-[11px] text-text-muted">{@context.area}</p>
            </div>
          </div>
        </div>

        <.live_component
          module={Contexla.Platform.Web.Intelligence.AiPanelComponent}
          id="ai-panel"
          current_user_context={@current_user_context}
          current_path="/"
          instances={[]}
        />
      </div>
    </aside>
    <button
      id="agent-workspace-backdrop"
      type="button"
      data-agent-workspace-close
      class="fixed inset-0 z-40 hidden bg-[#0F1330]/45 backdrop-blur-[2px] lg:hidden"
      aria-label="Close Contexla Agent"
    />
    """
  end

  attr :class, :any, default: nil

  def brand_mark(assigns) do
    ~H"""
    <svg class={@class} viewBox="0 0 32 32" role="img" aria-label="Contexla">
      <rect x="2" y="2" width="28" height="28" rx="9" fill="#5842F6" />
      <path
        d="M21.5 10.25A7.5 7.5 0 1 0 21.5 21.75"
        fill="none"
        stroke="white"
        stroke-width="2.8"
        stroke-linecap="round"
      />
      <path
        d="M19 12.5L23 16L19 19.5"
        fill="none"
        stroke="#FF8068"
        stroke-width="2.4"
        stroke-linecap="round"
        stroke-linejoin="round"
      />
    </svg>
    """
  end

  attr :flash, :map, required: true
  attr :id, :string, default: "flash-group"

  def flash_group(assigns) do
    ~H"""
    <Contexla.UI.Kit.Toast.toast flash={@flash} id={@id} />
    """
  end

  def theme_toggle(assigns) do
    ~H"""
    <div class="flex items-center rounded-xl border border-border bg-surface-raised p-1">
      <button
        type="button"
        data-theme-choice="light"
        class="rounded-lg px-3 py-1.5 text-xs text-text-muted"
      >Light</button>
      <button
        type="button"
        data-theme-choice="dark"
        class="rounded-lg px-3 py-1.5 text-xs text-text-muted"
      >Dark</button>
    </div>
    """
  end

  defp nav_item_class(active?) do
    [
      "mx-2 flex items-center gap-2 rounded-lg px-2 py-1.5 text-xs transition-colors",
      if(active?,
        do: "bg-primary-subtle font-medium text-primary",
        else: "text-text-muted hover:bg-surface-raised hover:text-text"
      )
    ]
  end

  defp flyout_item_class(active?) do
    [
      "flex items-center gap-2.5 rounded-lg px-2.5 py-1.5 text-xs transition-colors",
      if(active?,
        do: "bg-primary-subtle font-medium text-primary",
        else: "text-text-muted hover:bg-surface-raised hover:text-text"
      )
    ]
  end

  defp instance_active?(current_path, instance_id),
    do: String.starts_with?(current_path, "/applications/#{instance_id}")

  defp applications_active?(current_path),
    do: current_path == "/applications"

  defp management_active?(current_path),
    do: Enum.any?(@management_prefixes, &String.starts_with?(current_path, &1))

  defp favorites_active?(user_bookmarks, current_url),
    do: Enum.any?(user_bookmarks, fn bm -> bm.url == current_url end)

  defp find_bookmark(user_bookmarks, current_url),
    do: Enum.find(user_bookmarks, fn bm -> bm.url == current_url end)

  defp bookmarkable?(path),
    do: Contexla.Platform.Web.BookmarkPolicy.bookmarkable?(path)

  defp agent_context(current_path, instances) do
    case Enum.find(instances, &instance_active?(current_path, &1.id)) do
      nil ->
        platform_agent_context(current_path)

      instance ->
        %{
          level: "Application Instance",
          title: instance.name,
          area: instance_area(current_path, instance),
          icon: instance.icon
        }
    end
  end

  defp platform_agent_context(current_path) do
    {title, area, icon} =
      cond do
        current_path == "/" ->
          {"Home", "Platform overview", "hero-home"}

        String.starts_with?(current_path, "/applications/new") ->
          {"New Application Instance", "Application setup", "hero-plus"}

        String.starts_with?(current_path, "/agent") ->
          {"Agent", "AI workspace", "hero-sparkles"}

        current_path == "/approvals" ->
          {"Approvals", "Pending agent approval requests", "hero-check-circle"}

        current_path == "/connections" ->
          {"Connections", "External system connections", "hero-link"}

        String.starts_with?(current_path, "/secrets") ->
          {"Secrets", "Installation credentials", "hero-key"}

        current_path == "/notifications" ->
          {"Notifications", "Notification groups and recipients", "hero-bell"}

        current_path == "/settings" ->
          {"Platform settings", "Installation configuration", "hero-cog-6-tooth"}

        String.starts_with?(current_path, "/views") ->
          {"Views", "Audience presentation views", "hero-presentation-chart-line"}

        current_path == "/operations" ->
          {"Operations", "Installation health and execution activity", "hero-command-line"}

        current_path == "/admin" ->
          {"Administration", "Platform administration tools", "hero-shield-check"}

        current_path == "/admin/users" ->
          {"Users", "Platform user accounts", "hero-users"}

        current_path == "/admin/jobs" ->
          {"Job Queue", "Failed and discarded background jobs", "hero-queue-list"}

        String.starts_with?(current_path, "/users/settings") ->
          {"Account settings", "Administrator account", "hero-user-circle"}

        true ->
          {"Applications", "Platform overview", "hero-squares-2x2"}
      end

    %{level: "Platform", title: title, area: area, icon: icon}
  end

  defp instance_area(current_path, instance) do
    suffix = String.replace_prefix(current_path, "/applications/#{instance.id}", "")

    case suffix do
      "" -> "Application overview"
      "/" -> "Application overview"
      "/settings" -> "General settings"
      path -> path |> String.trim("/") |> String.replace(~r/[-_]/, " ") |> String.capitalize()
    end
  end
end
