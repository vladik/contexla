defmodule Contexla.Platform.Web.Applications.IndexLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.{Applications, Categorization, Identity, System}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Applications")
     |> assign(:breadcrumbs, [%{label: "Applications", href: nil}])
     |> assign(:tab, :instances)
     |> assign(:search_text, "")
     |> assign(:tag_filter_ids, [])
     |> assign(:is_filtering, false)
     |> load_data()}
  end

  @impl true
  def handle_params(%{"tab" => "installed"}, _uri, socket) do
    {:noreply, assign(socket, :tab, :installed)}
  end

  def handle_params(_params, _uri, socket) do
    {:noreply, assign(socket, :tab, :instances)}
  end

  # ── Filter events ──────────────────────────────────────────────────────────

  @impl true
  def handle_event("search_changed", %{"search" => text}, socket) do
    {:noreply, socket |> assign(:search_text, text) |> apply_instance_filter()}
  end

  @impl true
  def handle_event("filter_tags_changed", %{"values" => values}, socket) do
    authorized_ids = MapSet.new(socket.assigns.filter_options, & &1.value)

    selected =
      values
      |> Enum.reject(&(&1 == ""))
      |> Enum.filter(&MapSet.member?(authorized_ids, &1))

    {:noreply, socket |> assign(:tag_filter_ids, selected) |> apply_instance_filter()}
  end

  @impl true
  def handle_event("clear_search", _params, socket) do
    {:noreply, socket |> assign(:search_text, "") |> apply_instance_filter()}
  end

  @impl true
  def handle_event("clear_filters", _params, socket) do
    {:noreply,
     socket
     |> assign(:search_text, "")
     |> assign(:tag_filter_ids, [])
     |> apply_instance_filter()}
  end

  # ── Reorder events (blocked while filtering) ───────────────────────────────

  @impl true
  def handle_event(event, _params, %{assigns: %{is_filtering: true}} = socket)
      when event in ["move_group_up", "move_group_down", "move_instance_up", "move_instance_down"] do
    {:noreply, socket}
  end

  @impl true
  def handle_event("move_group_up", %{"app_id" => app_id}, socket) do
    groups = socket.assigns.grouped_instances
    idx = Enum.find_index(groups, &(&1.app_id == app_id))

    socket =
      if idx && idx > 0 do
        groups = swap_at(groups, idx, idx - 1)

        socket
        |> assign(:grouped_instances, groups)
        |> apply_instance_filter()
        |> save_order_preference()
      else
        socket
      end

    {:noreply, socket}
  end

  def handle_event("move_group_down", %{"app_id" => app_id}, socket) do
    groups = socket.assigns.grouped_instances
    idx = Enum.find_index(groups, &(&1.app_id == app_id))

    socket =
      if idx && idx < length(groups) - 1 do
        groups = swap_at(groups, idx, idx + 1)

        socket
        |> assign(:grouped_instances, groups)
        |> apply_instance_filter()
        |> save_order_preference()
      else
        socket
      end

    {:noreply, socket}
  end

  def handle_event("move_instance_up", %{"instance_id" => iid, "app_id" => app_id}, socket) do
    socket = update_instance_order(socket, app_id, iid, :up)
    {:noreply, socket}
  end

  def handle_event("move_instance_down", %{"instance_id" => iid, "app_id" => app_id}, socket) do
    socket = update_instance_order(socket, app_id, iid, :down)
    {:noreply, socket}
  end

  defp update_instance_order(socket, app_id, instance_id, direction) do
    groups = socket.assigns.grouped_instances
    group_idx = Enum.find_index(groups, &(&1.app_id == app_id))

    if group_idx do
      group = Enum.at(groups, group_idx)
      instances = group.instances
      inst_idx = Enum.find_index(instances, &(&1.id == instance_id))

      new_inst_idx =
        case direction do
          :up -> inst_idx && inst_idx > 0 && inst_idx - 1
          :down -> inst_idx && inst_idx < length(instances) - 1 && inst_idx + 1
        end

      if new_inst_idx do
        new_instances = swap_at(instances, inst_idx, new_inst_idx)
        new_group = %{group | instances: new_instances}
        new_groups = List.replace_at(groups, group_idx, new_group)

        socket
        |> assign(:grouped_instances, new_groups)
        |> apply_instance_filter()
        |> save_order_preference()
      else
        socket
      end
    else
      socket
    end
  end

  defp swap_at(list, idx_a, idx_b) do
    a = Enum.at(list, idx_a)
    b = Enum.at(list, idx_b)

    list
    |> List.replace_at(idx_a, b)
    |> List.replace_at(idx_b, a)
  end

  defp save_order_preference(socket) do
    user_id = socket.assigns.current_user_context.user.id
    group_order = Enum.map(socket.assigns.grouped_instances, & &1.app_id)

    instance_order =
      Map.new(socket.assigns.grouped_instances, fn g ->
        {g.app_id, Enum.map(g.instances, & &1.id)}
      end)

    Identity.put_user_preference(user_id, "applications_order", %{
      "groups" => group_order,
      "instances" => instance_order
    })

    socket
  end

  defp load_data(socket) do
    ctx = socket.assigns.current_user_context
    user_id = ctx.user.id

    applications = Applications.list_installed_applications(ctx)
    instances = Applications.list_instances(ctx)

    app_map = Map.new(applications, &{&1.id, &1})

    pref = Identity.get_user_preference(user_id, "applications_order")
    saved_group_order = Map.get(pref, "groups", [])
    saved_instance_order = Map.get(pref, "instances", %{})

    instances_by_app = Enum.group_by(instances, & &1.application_id)
    instance_count_by_app = Map.new(instances_by_app, fn {id, list} -> {id, length(list)} end)

    app_ids_with_instances = Map.keys(instances_by_app)
    ordered_known = Enum.filter(saved_group_order, &(&1 in app_ids_with_instances))
    remaining = Enum.sort(app_ids_with_instances -- ordered_known)
    group_order = ordered_known ++ remaining

    grouped_instances =
      Enum.map(group_order, fn app_id ->
        app_def = Map.get(app_map, app_id)
        raw_instances = Map.get(instances_by_app, app_id, [])
        saved_order = Map.get(saved_instance_order, app_id, [])

        ordered_known_inst =
          saved_order
          |> Enum.filter(fn id -> Enum.any?(raw_instances, &(&1.id == id)) end)
          |> Enum.map(fn id -> Enum.find(raw_instances, &(&1.id == id)) end)

        remaining_inst =
          raw_instances
          |> Enum.filter(fn i -> i.id not in saved_order end)
          |> Enum.sort_by(& &1.name)

        %{
          app_id: app_id,
          app_name: (app_def && app_def.name) || humanize_app_id(app_id),
          app_icon: (app_def && app_def.icon) || "hero-cube",
          instances: ordered_known_inst ++ remaining_inst
        }
      end)

    instance_ids = Enum.map(instances, & &1.id)

    {:ok, instance_tags} =
      Categorization.list_tags_for_resources(ctx, "application_instance", instance_ids)

    filter_options = compute_filter_options(instance_tags)

    socket
    |> assign(:applications, applications)
    |> assign(:grouped_instances, grouped_instances)
    |> assign(:instance_count_by_app, instance_count_by_app)
    |> assign(:instance_tags, instance_tags)
    |> assign(:filter_options, filter_options)
    |> assign(:can_create, can_create_instance?(ctx))
    |> apply_instance_filter()
  end

  defp compute_filter_options(instance_tags) do
    instance_tags
    |> Map.values()
    |> List.flatten()
    |> Enum.uniq_by(& &1.id)
    |> Enum.sort_by(&{String.downcase(&1.name), &1.id})
    |> Enum.map(&%{value: &1.id, label: &1.name})
  end

  defp apply_instance_filter(socket) do
    search = String.trim(socket.assigns[:search_text] || "")
    tag_ids = socket.assigns[:tag_filter_ids] || []
    groups = socket.assigns.grouped_instances
    instance_tags = socket.assigns.instance_tags

    display_groups =
      groups
      |> Enum.map(fn group ->
        instances =
          Enum.filter(group.instances, fn inst ->
            matches_search?(inst, group.app_name, search) and
              matches_tags?(inst, instance_tags, tag_ids)
          end)

        %{group | instances: instances}
      end)
      |> Enum.reject(&(&1.instances == []))

    is_filtering = search != "" or tag_ids != []

    socket
    |> assign(:display_groups, display_groups)
    |> assign(:is_filtering, is_filtering)
  end

  defp matches_search?(_inst, _app_name, ""), do: true

  defp matches_search?(inst, app_name, search) do
    lower = String.downcase(search)

    String.contains?(String.downcase(inst.name), lower) or
      String.contains?(String.downcase(app_name), lower)
  end

  defp matches_tags?(_inst, _instance_tags, []), do: true

  defp matches_tags?(inst, instance_tags, tag_ids) do
    assigned = Map.get(instance_tags, inst.id, [])
    assigned_ids = Enum.map(assigned, & &1.id)
    Enum.any?(tag_ids, &(&1 in assigned_ids))
  end

  defp can_create_instance?(%{role: :admin}), do: true

  defp can_create_instance?(_ctx) do
    System.get_setting("allow_user_instance_creation") == "true"
  end

  defp format_instance_count(0), do: "No instances"
  defp format_instance_count(1), do: "1 instance"
  defp format_instance_count(n), do: "#{n} instances"

  defp humanize_app_id(app_id) do
    app_id
    |> String.split(".")
    |> List.last()
    |> String.replace("-", " ")
    |> String.split()
    |> Enum.map(&String.capitalize/1)
    |> Enum.join(" ")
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
      <.surface>
        <:header>
          <.header id="applications-header" icon="hero-squares-2x2">
            Applications
            <:actions>
              <UIButton.button :if={@can_create} href="/applications/new" variant="primary" size="sm">
                <.icon name="hero-plus" class="size-4" /> New Instance
              </UIButton.button>
            </:actions>
          </.header>
        </:header>

        <.tabs id="applications-tabs" class="mb-5">
          <:tab
            label="Instances"
            icon="hero-squares-2x2"
            patch={~p"/applications?tab=instances"}
            selected={@tab == :instances}
          />
          <:tab
            label="Installed Applications"
            icon="hero-cube-transparent"
            patch={~p"/applications?tab=installed"}
            selected={@tab == :installed}
          />
        </.tabs>

        <%!-- Instances tab --%>
        <div :if={@tab == :instances}>
          <%!-- Search + tag filter toolbar --%>
          <div class="mb-4 flex flex-wrap items-center gap-2">
            <form
              id="instance-search-form"
              phx-change="search_changed"
              class="relative min-w-[12rem] flex-1"
            >
              <input
                id="instance-search"
                type="text"
                name="search"
                value={@search_text}
                placeholder="Search instances…"
                phx-debounce="200"
                autocomplete="off"
                class="block w-full rounded-lg border border-border bg-surface py-1.5 pl-3 pr-8 text-sm text-text placeholder:text-text-muted focus:border-primary focus:outline-none"
              />
              <button
                :if={@search_text != ""}
                type="button"
                phx-click="clear_search"
                class="absolute inset-y-0 right-2 flex items-center text-text-muted hover:text-text focus:outline-none"
                aria-label="Clear search"
              >
                <.icon name="hero-x-mark" class="size-4" />
              </button>
            </form>
            <.multi_select
              :if={@filter_options != []}
              id="instance-tag-filter"
              label="Filter"
              icon="hero-tag"
              options={@filter_options}
              selected_values={@tag_filter_ids}
              event="filter_tags_changed"
            />
          </div>

          <%!-- Empty state: no instances at all --%>
          <div
            :if={@grouped_instances == []}
            class="rounded-2xl border border-border bg-surface px-4 py-10 text-center text-sm text-text-muted sm:px-5"
          >
            No Application Instances configured yet.
            <a
              :if={@can_create}
              href="/applications/new"
              class="ml-1 font-medium text-primary hover:underline"
            >
              Create one
            </a>
          </div>

          <%!-- Empty state: filters active but no matches --%>
          <div
            :if={@grouped_instances != [] and @display_groups == []}
            class="rounded-2xl border border-border bg-surface px-4 py-10 text-center text-sm text-text-muted sm:px-5"
          >
            No instances match the current filters.
            <button
              phx-click="clear_filters"
              class="ml-1 font-medium text-primary hover:underline"
            >
              Clear filters
            </button>
          </div>

          <div
            :for={{group, group_idx} <- Enum.with_index(@display_groups)}
            class="mb-4 overflow-hidden rounded-2xl border border-border bg-surface"
          >
            <div class="group/header flex items-center justify-between border-b border-border px-4 py-3 sm:px-5">
              <div class="flex items-center gap-2.5">
                <span class="grid size-8 shrink-0 place-items-center rounded-lg bg-primary-subtle text-primary">
                  <.icon name={group.app_icon} class="size-4" />
                </span>
                <h2 class="text-sm font-semibold text-text">{group.app_name}</h2>
              </div>
              <div :if={not @is_filtering} class="flex items-center gap-0">
                <button
                  :if={group_idx > 0}
                  phx-click="move_group_up"
                  phx-value-app_id={group.app_id}
                  class="rounded p-1 text-text-muted [@media(hover:hover)]:opacity-0 transition-opacity group-hover/header:opacity-100 group-focus-within/header:opacity-100"
                  aria-label="Move group up"
                >
                  <.icon name="hero-chevron-up" class="size-4" />
                </button>
                <button
                  :if={group_idx < length(@display_groups) - 1}
                  phx-click="move_group_down"
                  phx-value-app_id={group.app_id}
                  class="rounded p-1 text-text-muted [@media(hover:hover)]:opacity-0 transition-opacity group-hover/header:opacity-100 group-focus-within/header:opacity-100"
                  aria-label="Move group down"
                >
                  <.icon name="hero-chevron-down" class="size-4" />
                </button>
              </div>
            </div>

            <div class="divide-y divide-border">
              <div
                :for={{instance, inst_idx} <- Enum.with_index(group.instances)}
                class="group/row flex items-center gap-1 px-3 py-2 sm:px-4"
              >
                <div
                  :if={not @is_filtering}
                  class="flex shrink-0 flex-col gap-0 [@media(hover:hover)]:opacity-0 transition-opacity group-hover/row:opacity-100 group-focus-within/row:opacity-100"
                >
                  <button
                    :if={inst_idx > 0}
                    phx-click="move_instance_up"
                    phx-value-instance_id={instance.id}
                    phx-value-app_id={group.app_id}
                    class="text-text-muted"
                    aria-label="Move instance up"
                  >
                    <.icon name="hero-chevron-up" class="size-3.5" />
                  </button>
                  <button
                    :if={inst_idx < length(group.instances) - 1}
                    phx-click="move_instance_down"
                    phx-value-instance_id={instance.id}
                    phx-value-app_id={group.app_id}
                    class="text-text-muted"
                    aria-label="Move instance down"
                  >
                    <.icon name="hero-chevron-down" class="size-3.5" />
                  </button>
                </div>
                <a
                  href={"/applications/#{instance.id}"}
                  class="flex min-w-0 flex-1 items-center gap-3 rounded-lg px-2 py-1.5"
                >
                  <div class="min-w-0 flex-1">
                    <div class="flex flex-wrap items-center gap-x-2 gap-y-1">
                      <p class="truncate text-sm font-medium text-text">{instance.name}</p>
                      <% tags = Map.get(@instance_tags, instance.id, []) %>
                      <div :if={tags != []} class="flex flex-wrap items-center gap-1">
                        <.badge :for={tag <- Enum.take(tags, 3)} variant="neutral">{tag.name}</.badge>
                        <.badge :if={length(tags) > 3} variant="neutral">
                          +{length(tags) - 3} more
                        </.badge>
                      </div>
                    </div>
                    <p
                      :if={instance.description && instance.description != ""}
                      class="mt-0.5 truncate text-xs text-text-muted"
                    >
                      {instance.description}
                    </p>
                  </div>
                  <.icon name="hero-chevron-right" class="size-4 shrink-0 text-text-muted" />
                </a>
              </div>
            </div>
          </div>
        </div>

        <%!-- Installed Applications tab --%>
        <div :if={@tab == :installed}>
          <div
            :if={@applications == []}
            class="rounded-2xl border border-border bg-surface px-4 py-10 text-center text-sm text-text-muted sm:px-5"
          >
            No Applications installed.
          </div>

          <div class="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3">
            <div
              :for={app <- @applications}
              class="flex flex-col overflow-hidden rounded-2xl border border-border bg-surface"
            >
              <div class="flex items-start gap-3 p-4">
                <span class="grid size-10 shrink-0 place-items-center rounded-xl bg-primary-subtle text-primary">
                  <.icon name={app.icon} class="size-5" />
                </span>
                <div class="min-w-0 flex-1">
                  <h3 class="text-sm font-semibold text-text">{app.name}</h3>
                  <p class="mt-0.5 text-xs text-text-muted">{app.description}</p>
                  <div class="mt-2 flex items-center gap-2 text-xs text-text-muted">
                    <span>v{app.version}</span>
                    <span>·</span>
                    <span>{format_instance_count(Map.get(@instance_count_by_app, app.id, 0))}</span>
                  </div>
                </div>
              </div>
              <div class="mt-auto border-t border-border px-4 py-3">
                <UIButton.button
                  :for={surface <- Enum.filter(app.surfaces, &(&1.role == :new))}
                  href={"/applications/new/#{URI.encode_www_form(app.id)}/#{surface.path}"}
                  variant="primary"
                  size="sm"
                  class="w-full justify-center"
                >
                  Create Instance
                </UIButton.button>
              </div>
            </div>
          </div>
        </div>
      </.surface>
    </Layouts.app>
    """
  end
end
