defmodule Contexla.Platform.Web.Views.SettingsLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Views
  alias Contexla.Platform.Applications
  alias Contexla.Platform.BundleRegistry

  @impl true
  def mount(params, _session, socket) do
    ctx = socket.assigns.current_user_context
    id = params["id"]

    if id do
      mount_edit(socket, ctx, id)
    else
      mount_new(socket, ctx)
    end
  end

  defp mount_new(socket, ctx) do
    all_instances = Applications.list_instances(ctx)

    eligible_instances =
      Enum.filter(all_instances, fn inst ->
        case BundleRegistry.list_view_definitions(inst.application_id) do
          {:ok, [_ | _]} -> true
          _ -> false
        end
      end)

    {:ok,
     socket
     |> assign(:page_title, "Create View")
     |> assign(:breadcrumbs, [
       %{label: "Views", href: "/views"},
       %{label: "Create View", href: nil}
     ])
     |> assign(:mode, :new)
     |> assign(:view, nil)
     |> assign(:eligible_instances, eligible_instances)
     |> assign(:selected_instance_id, "")
     |> assign(:selected_definition_id, "")
     |> assign(:available_definitions, [])
     |> assign(:is_admin, ctx.role == :admin)
     |> assign(:definition, nil)
     |> assign(:settings_data, %{})
     |> assign(:view_config, %{})
     |> assign(:form, build_new_form())}
  end

  defp mount_edit(socket, ctx, id) do
    case Views.fetch(ctx, id) do
      {:ok, view} ->
        all_instances = Applications.list_instances(ctx)
        instance = Enum.find(all_instances, &(&1.id == view.application_instance_id))

        definitions =
          if instance do
            case BundleRegistry.list_view_definitions(instance.application_id) do
              {:ok, defs} -> defs
              _ -> []
            end
          else
            []
          end

        definition = Enum.find(definitions, &(&1.id == view.view_definition_id))

        settings_data =
          if definition do
            try do
              case definition.module.settings_data(view.application_instance_id, view.config) do
                {:ok, data} -> data
                _ -> %{}
              end
            rescue
              _ -> %{}
            end
          else
            %{}
          end

        {:ok,
         socket
         |> assign(:page_title, "#{view.name} — View Settings")
         |> assign(:breadcrumbs, [
           %{label: "Views", href: "/views"},
           %{label: view.name, href: nil}
         ])
         |> assign(:mode, :edit)
         |> assign(:view, view)
         |> assign(:eligible_instances, [])
         |> assign(:selected_instance_id, view.application_instance_id)
         |> assign(:selected_definition_id, view.view_definition_id)
         |> assign(:available_definitions, definitions)
         |> assign(:definition, definition)
         |> assign(:settings_data, settings_data)
         |> assign(:view_config, view.config || %{})
         |> assign(:is_admin, ctx.role == :admin)
         |> assign(:form, build_edit_form(view))}

      {:error, _} ->
        {:ok, push_navigate(socket, to: "/views")}
    end
  end

  @impl true
  def handle_event("select_instance", %{"value" => instance_id}, socket) do
    ctx = socket.assigns.current_user_context
    all_instances = Applications.list_instances(ctx)
    instance = Enum.find(all_instances, &(&1.id == instance_id))

    definitions =
      if instance do
        case BundleRegistry.list_view_definitions(instance.application_id) do
          {:ok, defs} -> defs
          _ -> []
        end
      else
        []
      end

    {:noreply,
     socket
     |> assign(:selected_instance_id, instance_id)
     |> assign(:selected_definition_id, "")
     |> assign(:available_definitions, definitions)}
  end

  @impl true
  def handle_event("select_definition", %{"value" => definition_id}, socket) do
    definition = Enum.find(socket.assigns.available_definitions, &(&1.id == definition_id))
    instance_id = socket.assigns.selected_instance_id

    settings_data =
      if definition && instance_id != "" do
        try do
          case definition.module.settings_data(instance_id, %{}) do
            {:ok, data} -> data
            _ -> %{}
          end
        rescue
          _ -> %{}
        end
      else
        %{}
      end

    {:noreply,
     socket
     |> assign(:selected_definition_id, definition_id)
     |> assign(:definition, definition)
     |> assign(:settings_data, settings_data)}
  end

  @impl true
  def handle_event("validate", %{"view" => params}, socket) do
    cs = build_validate_changeset(socket.assigns.mode, socket.assigns.view, params)
    {:noreply, assign(socket, :form, to_form(cs, as: :view))}
  end

  @impl true
  def handle_event("save", %{"view" => view_params} = all_params, socket) do
    ctx = socket.assigns.current_user_context
    config_params = all_params["config"] || %{}

    case socket.assigns.mode do
      :new -> handle_create(socket, ctx, view_params, config_params)
      :edit -> handle_update(socket, ctx, socket.assigns.view.id, view_params, config_params)
    end
  end

  @impl true
  def handle_event("publish", _params, socket) do
    ctx = socket.assigns.current_user_context
    view = socket.assigns.view

    case Views.publish(ctx, view.id) do
      {:ok, updated} ->
        {:noreply,
         socket
         |> assign(:view, updated)
         |> assign(:form, build_edit_form(updated))
         |> put_flash(:success, "View published.")}

      {:error, :unauthorized} ->
        {:noreply, put_flash(socket, :error, "Only administrators can publish Views.")}

      {:error, :already_published} ->
        {:noreply, put_flash(socket, :error, "This View is already published.")}

      {:error, :instance_not_active} ->
        {:noreply,
         put_flash(socket, :error, "The Application Instance must be active before publishing.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not publish View. Check configuration.")}
    end
  end

  @impl true
  def handle_event("unpublish", _params, socket) do
    ctx = socket.assigns.current_user_context
    view = socket.assigns.view

    case Views.unpublish(ctx, view.id) do
      {:ok, updated} ->
        {:noreply,
         socket
         |> assign(:view, updated)
         |> assign(:form, build_edit_form(updated))
         |> put_flash(:success, "View unpublished. Settings can now be edited.")}

      {:error, :unauthorized} ->
        {:noreply, put_flash(socket, :error, "Only administrators can unpublish Views.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not unpublish View.")}
    end
  end

  defp handle_create(socket, ctx, view_params, config_params) do
    attrs = %{
      "application_instance_id" => socket.assigns.selected_instance_id,
      "view_definition_id" => socket.assigns.selected_definition_id,
      "name" => view_params["name"],
      "slug" => view_params["slug"],
      "config" => config_params,
      "access_mode" => view_params["access_mode"] || "authenticated"
    }

    case Views.create(ctx, attrs) do
      {:ok, view} ->
        {:noreply, push_navigate(socket, to: "/views/#{view.id}/edit")}

      {:error, %Ecto.Changeset{} = cs} ->
        {:noreply, assign(socket, :form, to_form(cs, as: :view))}

      {:error, :definition_not_found} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Selected View not found. Select a valid instance and View."
         )}

      {:error, :instance_not_found} ->
        {:noreply, put_flash(socket, :error, "Application Instance not found.")}

      {:error, :config_validation_failed} ->
        {:noreply, put_flash(socket, :error, "Configuration validation failed.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not create View.")}
    end
  end

  defp handle_update(socket, ctx, id, view_params, config_params) do
    attrs = %{
      "name" => view_params["name"],
      "slug" => view_params["slug"],
      "access_mode" => view_params["access_mode"] || "authenticated",
      "config" => config_params
    }

    case Views.update(ctx, id, attrs) do
      {:ok, updated} ->
        {:noreply,
         socket
         |> assign(:view, updated)
         |> assign(:view_config, updated.config || %{})
         |> assign(:form, build_edit_form(updated))
         |> put_flash(:success, "View settings saved.")}

      {:error, %Ecto.Changeset{} = cs} ->
        {:noreply, assign(socket, :form, to_form(cs, as: :view))}

      {:error, :already_published} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "This View is published. Unpublish it before editing settings."
         )}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not save View settings.")}
    end
  end

  defp build_new_form do
    to_form(%{"name" => "", "slug" => "", "access_mode" => "authenticated"}, as: :view)
  end

  defp build_edit_form(view) do
    to_form(
      %{
        "name" => view.name,
        "slug" => view.slug,
        "access_mode" => to_string(view.access_mode)
      },
      as: :view
    )
  end

  defp build_validate_changeset(:new, _view, params) do
    import Ecto.Changeset

    {%{},
     %{
       name: :string,
       slug: :string,
       access_mode: :string
     }}
    |> cast(params, [:name, :slug, :access_mode])
    |> validate_required([:name, :slug])
  end

  defp build_validate_changeset(:edit, view, params) do
    alias Contexla.Platform.Views.View

    (view || %View{})
    |> View.update_changeset(params)
    |> Map.put(:action, :validate)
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
          <.header
            id="views-settings-header"
            icon={if @mode == :new, do: "hero-plus-circle", else: "hero-presentation-chart-line"}
          >
            {if @mode == :new, do: "Create View", else: @view.name}
            <:subtitle>
              {if @mode == :new,
                do: "Configure a new audience View from an installed Application.",
                else: "View settings and publication."}
            </:subtitle>
            <:actions :if={@mode == :edit && @view}>
              <UIButton.button
                :if={@view.published_at && @is_admin}
                type="button"
                phx-click="unpublish"
                variant="outline"
                size="sm"
              >
                Unpublish
              </UIButton.button>
              <UIButton.button
                :if={!@view.published_at && @is_admin}
                type="button"
                phx-click="publish"
                variant="primary"
                size="sm"
              >
                Publish
              </UIButton.button>
              <.link
                href={~p"/views/#{@view.id}/preview"}
                class="text-sm font-medium text-primary hover:underline"
              >
                Preview
              </.link>
            </:actions>
          </.header>
        </:header>

        <%!-- Published notice --%>
        <div
          :if={@mode == :edit && @view && @view.published_at}
          class="mb-4 flex items-start gap-3 rounded-lg border border-amber-300 bg-amber-50 p-3 dark:border-amber-700 dark:bg-amber-950"
        >
          <.icon name="hero-lock-closed" class="mt-0.5 size-5 shrink-0 text-amber-600" />
          <div>
            <p class="text-sm font-medium text-amber-800 dark:text-amber-200">
              This View is published. Settings are read-only.
            </p>
            <p :if={@is_admin} class="mt-0.5 text-xs text-amber-700 dark:text-amber-300">
              Unpublish it before making changes.
            </p>
            <p :if={!@is_admin} class="mt-0.5 text-xs text-amber-700 dark:text-amber-300">
              An administrator must unpublish this View before settings can be edited.
            </p>
          </div>
        </div>

        <%!-- New View form --%>
        <.panel :if={@mode == :new}>
          <.form for={@form} id="view-create-form" phx-change="validate" phx-submit="save">
            <.form_layout>
              <.form_section
                title="Application Instance"
                description="Select the Application Instance and View."
              >
                <div>
                  <label class="mb-1.5 block text-sm font-medium text-text-muted">
                    Application Instance
                  </label>
                  <select
                    phx-change="select_instance"
                    class="block w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text focus:outline-none focus:ring-2 focus:ring-primary/50"
                  >
                    <option value="">Select an instance…</option>
                    <option
                      :for={inst <- @eligible_instances}
                      value={inst.id}
                      selected={@selected_instance_id == inst.id}
                    >
                      {inst.name}
                    </option>
                  </select>
                </div>

                <div :if={@available_definitions != []}>
                  <label class="mb-1.5 block text-sm font-medium text-text-muted">
                    View
                  </label>
                  <select
                    phx-change="select_definition"
                    class="block w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text focus:outline-none focus:ring-2 focus:ring-primary/50"
                  >
                    <option value="">Select a View…</option>
                    <option
                      :for={defn <- @available_definitions}
                      value={defn.id}
                      selected={@selected_definition_id == defn.id}
                    >
                      {defn.label}{if defn.description != "",
                        do: " — #{defn.description}",
                        else: ""}
                    </option>
                  </select>
                </div>
              </.form_section>

              <%!-- Application-provided configuration, submitted with the form --%>
              <.form_section
                :if={@definition}
                title="Configuration"
                description={"Settings for #{@definition.label}."}
              >
                {@definition.module.settings(%{
                  settings_data: @settings_data,
                  config: %{}
                })}
              </.form_section>

              <.form_section
                title="Identity"
                description="Set the display name, URL slug and access mode."
              >
                <.input field={@form[:name]} label="Name" required />
                <.input field={@form[:slug]} label="URL slug" placeholder="my-status-page" required />
                <p class="text-xs text-text-muted">
                  Served at <span class="font-mono">/v/{@form[:slug].value}</span>
                </p>
                <div>
                  <label class="mb-1.5 block text-sm font-medium text-text-muted">
                    Access mode
                  </label>
                  <select
                    name="view[access_mode]"
                    class="block w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text focus:outline-none focus:ring-2 focus:ring-primary/50"
                  >
                    <option value="authenticated">Authenticated — requires login</option>
                    <option value="public">Public — anyone with the URL</option>
                  </select>
                </div>
              </.form_section>

              <:actions>
                <UIButton.button navigate={~p"/views"} variant="ghost" size="sm">Cancel</UIButton.button>
                <UIButton.button type="submit" variant="primary" size="sm">Create View</UIButton.button>
              </:actions>
            </.form_layout>
          </.form>
        </.panel>

        <%!-- Edit View form --%>
        <.panel :if={@mode == :edit && @view}>
          <.form for={@form} id="view-edit-form" phx-change="validate" phx-submit="save">
            <.form_layout>
              <%!-- Application-provided configuration, submitted with the form --%>
              <.form_section
                :if={@definition}
                title="Configuration"
                description={"Settings for #{@definition.label}."}
              >
                <%!--
                  Dynamic dispatch: settings/1 is called as a plain function, not
                  via the <.component> syntax. __changed__: %{} satisfies the
                  Phoenix.Component assigns contract required by the ~H sigil inside
                  the view module. The view module uses Map.merge (not assign/2) to
                  build its own assigns, avoiding the assign/2 plain-map error.
                  Both are needed: Map.merge removes the error source; __changed__
                  provides the tracking key the ~H macro expects.
                --%>
                {@definition.module.settings(%{
                  settings_data: @settings_data,
                  config: @view_config,
                  __changed__: %{}
                })}
              </.form_section>

              <.form_section
                title="Identity"
                description="Update the display name, URL slug and access mode."
              >
                <.input
                  field={@form[:name]}
                  label="Name"
                  required
                  disabled={!!@view.published_at}
                />
                <.input
                  field={@form[:slug]}
                  label="URL slug"
                  required
                  disabled={!!@view.published_at}
                />
                <p :if={!@view.published_at} class="text-xs text-text-muted">
                  Served at <span class="font-mono">/v/{@form[:slug].value}</span>
                </p>
                <div>
                  <label class="mb-1.5 block text-sm font-medium text-text-muted">
                    Access mode
                  </label>
                  <select
                    name="view[access_mode]"
                    disabled={!!@view.published_at}
                    class="block w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text focus:outline-none focus:ring-2 focus:ring-primary/50 disabled:opacity-50"
                  >
                    <option
                      value="authenticated"
                      selected={to_string(@view.access_mode) == "authenticated"}
                    >
                      Authenticated — requires login
                    </option>
                    <option value="public" selected={to_string(@view.access_mode) == "public"}>
                      Public — anyone with the URL
                    </option>
                  </select>
                </div>
              </.form_section>
              <:actions :if={!@view.published_at}>
                <UIButton.button navigate={~p"/views"} variant="ghost" size="sm">Cancel</UIButton.button>
                <UIButton.button type="submit" variant="primary" size="sm">Save settings</UIButton.button>
              </:actions>
            </.form_layout>
          </.form>
        </.panel>
      </.surface>
    </Layouts.app>
    """
  end
end
