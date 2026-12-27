defmodule Contexla.Platform.Web.Browsing.IdentitiesLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.{Applications, Browsing, Secrets}
  alias Contexla.Platform.Browsing.Profiles.Identity
  alias Contexla.Platform.Web.Browsing.BrowsingComponents

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:editing, nil)
     |> assign(:form, nil)
     |> assign(:instances, Applications.list_instances_unscoped())
     |> load_identities()}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    socket =
      case socket.assigns.live_action do
        :index ->
          socket
          |> assign(:page_title, "Identities")
          |> assign(:breadcrumbs, [
            %{label: "Browsing", href: "/browsing/browser-profiles"},
            %{label: "Identities", href: nil}
          ])
          |> assign(:editing, nil)
          |> assign(:form, nil)
          |> load_identities()

        :new ->
          socket
          |> assign(:page_title, "New Identity")
          |> assign(:breadcrumbs, [
            %{label: "Browsing", href: "/browsing/browser-profiles"},
            %{label: "Identities", href: "/browsing/identities"},
            %{label: "New", href: nil}
          ])
          |> assign(:editing, %Identity{})
          |> assign(:form, to_form(Identity.changeset(%Identity{}, %{})))

        :edit ->
          case Browsing.get_identity_profile(params["id"]) do
            {:ok, identity} ->
              socket
              |> assign(:page_title, identity.name)
              |> assign(:breadcrumbs, [
                %{label: "Browsing", href: "/browsing/browser-profiles"},
                %{label: "Identities", href: "/browsing/identities"},
                %{label: identity.name, href: nil}
              ])
              |> assign(:editing, identity)
              |> assign(:form, to_form(Identity.changeset(identity, %{})))

            {:error, _} ->
              push_navigate(socket, to: "/browsing/identities")
          end
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("validate", %{"identity" => attrs} = params, socket) do
    attrs =
      Map.put(attrs, "authorized_instance_ids", Map.get(params, "authorized_instance_ids", []))

    cs = Identity.changeset(socket.assigns.editing, attrs)
    {:noreply, assign(socket, :form, to_form(%{cs | action: :validate}))}
  end

  def handle_event("save", %{"identity" => attrs} = params, socket) do
    attrs =
      attrs
      |> Map.put("authorized_instance_ids", Map.get(params, "authorized_instance_ids", []))
      |> Map.put("auth_secret_id", Map.get(params, "auth_secret_id", ""))

    identity = socket.assigns.editing
    ctx = socket.assigns.current_user_context

    result =
      case identity do
        %Identity{id: nil} -> Browsing.create_identity_profile(ctx, attrs)
        identity -> Browsing.update_identity_profile(ctx, identity, attrs)
      end

    case result do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:success, "Identity saved.")
         |> push_navigate(to: "/browsing/identities")}

      {:error, %Ecto.Changeset{} = cs} ->
        {:noreply, assign(socket, :form, to_form(cs))}

      {:error, _} ->
        {:noreply,
         socket
         |> put_flash(:error, "Failed to save credentials. Please try again.")}
    end
  end

  def handle_event("delete", %{"id" => id}, socket) do
    case Browsing.get_identity_profile(id) do
      {:ok, identity} ->
        case Browsing.delete_identity_profile(identity) do
          {:ok, _} ->
            {:noreply,
             socket
             |> put_flash(:success, "Identity deleted.")
             |> load_identities()}

          {:error, _} ->
            {:noreply, socket |> put_flash(:error, "Failed to delete identity.")}
        end

      {:error, _} ->
        {:noreply, socket}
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
          <.header id="identities-header" icon="hero-identification">
            Identities
            <:subtitle>Authentication credentials for browser-based executions</:subtitle>
            <:actions>
              <UIButton.button
                :if={@live_action == :index}
                variant="primary"
                size="sm"
                navigate="/browsing/identities/new"
              >
                <.icon name="hero-plus" class="size-4" /> New identity
              </UIButton.button>
              <UIButton.button
                :if={@live_action != :index}
                variant="ghost"
                size="sm"
                navigate="/browsing/identities"
              >
                <.icon name="hero-arrow-left" class="size-4" /> All identities
              </UIButton.button>
            </:actions>
          </.header>
        </:header>

        <BrowsingComponents.browsing_nav current_path={@current_path} />

        <div :if={@live_action == :index}>
          <div
            :if={@identities == []}
            class="rounded-lg border border-border bg-surface p-8 text-center text-sm text-text-muted"
          >
            No identities yet. Create one to authenticate browser-based executions.
          </div>

          <div :if={@identities != []} class="divide-y divide-border rounded-lg border border-border">
            <div
              :for={identity <- @identities}
              class="flex items-center justify-between gap-3 px-4 py-3"
            >
              <div class="min-w-0">
                <div class="flex items-center gap-2">
                  <span class="font-medium text-text">{identity.name}</span>
                  <span class={[
                    "rounded px-1.5 py-0.5 text-xs",
                    if(identity.mode == :trusted,
                      do: "bg-amber-100 text-amber-700",
                      else: "bg-surface-raised text-text-muted"
                    )
                  ]}>
                    {identity.mode}
                  </span>
                  <span class={[
                    "rounded px-1.5 py-0.5 text-xs",
                    if(identity.access_mode == :shared,
                      do: "bg-green-50 text-green-700",
                      else: "bg-surface-raised text-text-muted"
                    )
                  ]}>
                    {identity.access_mode}
                  </span>
                </div>
                <div class="mt-0.5 text-xs text-text-muted">
                  {identity_method_summary(identity.config)}
                </div>
              </div>
              <div class="flex shrink-0 items-center gap-2">
                <UIButton.button
                  variant="ghost"
                  size="sm"
                  navigate={"/browsing/identities/#{identity.id}/edit"}
                >
                  Edit
                </UIButton.button>
                <UIButton.button
                  variant="ghost"
                  size="sm"
                  phx-click="delete"
                  phx-value-id={identity.id}
                  data-confirm="Delete this identity?"
                >
                  Delete
                </UIButton.button>
              </div>
            </div>
          </div>
        </div>

        <div :if={@live_action in [:new, :edit]} class="max-w-lg">
          <.form for={@form} phx-change="validate" phx-submit="save" class="space-y-4">
            <div>
              <label class="mb-1 block text-xs font-medium text-text-muted">Name</label>
              <.input field={@form[:name]} placeholder="e.g. Staging admin" />
            </div>
            <div>
              <label class="mb-1 block text-xs font-medium text-text-muted">Mode</label>
              <.input
                type="select"
                field={@form[:mode]}
                options={[
                  {"Visitor (normal public experience)", "visitor"},
                  {"Trusted (authenticated channel)", "trusted"}
                ]}
              />
            </div>
            <BrowsingComponents.access_control form={@form} instances={@instances} />
            <fieldset class="rounded-lg border border-border p-4">
              <legend class="px-1 text-xs font-medium text-text-muted">Authentication</legend>
              <p class="mb-3 text-xs text-text-muted">
                Select an authentication mode, then pick an existing secret or create a new one
                inline. Leave token and password blank to keep the existing assignment unchanged.
              </p>
              <div class="space-y-3">
                <div>
                  <label class="mb-1 block text-xs text-text-muted">Authentication mode</label>
                  <.input
                    type="select"
                    name="identity[config][auth_mode]"
                    value={get_in(@form.data.config || %{}, ["auth_mode"]) || "none"}
                    options={[
                      {"None — visitor profile", "none"},
                      {"Bearer token", "bearer"},
                      {"Basic auth (username + password)", "basic"}
                    ]}
                  />
                  <p class="mt-1 text-xs text-text-muted">
                    Setting mode to None clears any existing credential assignment.
                  </p>
                </div>
                <div>
                  <label class="mb-1 block text-xs text-text-muted">Authentication secret (optional — select to reuse an existing secret)</label>
                  <.input
                    type="select"
                    name="auth_secret_id"
                    value={current_auth_secret_id(@form.data)}
                    options={[
                      {"— None / enter inline below —", "none"}
                      | Secrets.picker_options(@current_user_context)
                    ]}
                  />
                  <p class="mt-1 text-xs text-text-muted">
                    Current: {auth_secret_summary(@form.data, @current_user_context)}
                  </p>
                </div>
                <div>
                  <label class="mb-1 block text-xs text-text-muted">New bearer token (creates a new secret)</label>
                  <input
                    type="password"
                    name="identity[config][bearer_token]"
                    value=""
                    placeholder="Paste token to create new secret"
                    autocomplete="new-password"
                    class="w-full rounded border border-border bg-surface-raised px-3 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary"
                  />
                </div>
                <div class="grid grid-cols-2 gap-3">
                  <div>
                    <label class="mb-1 block text-xs text-text-muted">New basic auth username</label>
                    <input
                      type="text"
                      name="identity[config][basic_auth][username]"
                      value=""
                      placeholder="username"
                      class="w-full rounded border border-border bg-surface-raised px-3 py-1.5 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary"
                    />
                  </div>
                  <div>
                    <label class="mb-1 block text-xs text-text-muted">New password (creates a new secret)</label>
                    <input
                      type="password"
                      name="identity[config][basic_auth][password]"
                      value=""
                      placeholder="Creates new secret"
                      autocomplete="new-password"
                      class="w-full rounded border border-border bg-surface-raised px-3 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary"
                    />
                  </div>
                </div>
                <div>
                  <label class="mb-1 block text-xs text-text-muted">Authorized origins</label>
                  <textarea
                    name="identity[config][authorized_origins]"
                    rows="2"
                    placeholder={"https://staging.example.com:443\nhttps://api.example.com:443"}
                    class="w-full rounded border border-border bg-surface-raised px-3 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary"
                  >{(get_in(@form.data.config || %{}, ["authorized_origins"]) || []) |> Enum.join("\n")}</textarea>
                  <p class="mt-1 text-xs text-text-muted">
                    One origin per line. Format: scheme + hostname + port (e.g. https://example.com:443).
                  </p>
                </div>
              </div>
            </fieldset>
            <div class="flex gap-2">
              <UIButton.button type="submit" variant="primary" size="sm">Save identity</UIButton.button>
              <UIButton.button type="button" variant="ghost" size="sm" navigate="/browsing/identities">Cancel</UIButton.button>
            </div>
          </.form>
        </div>
      </.surface>
    </Layouts.app>
    """
  end

  # ── Helpers ──────────────────────────────────────────────────────────────────

  defp load_identities(socket) do
    assign(socket, :identities, Browsing.list_identity_profiles())
  end

  defp identity_method_summary(%{"auth_mode" => "bearer"}), do: "Bearer token"
  defp identity_method_summary(%{"auth_mode" => "basic"}), do: "Basic auth"
  defp identity_method_summary(_), do: "No credentials configured"

  defp current_auth_secret_id(%Identity{id: nil}), do: "none"

  defp current_auth_secret_id(%Identity{id: id}) do
    case Secrets.get_usage_for_slot("browsing_identity", id, "authentication") do
      {:ok, usage} -> usage.secret_id
      {:error, _} -> "none"
    end
  end

  defp auth_secret_summary(%Identity{id: nil}, _ctx), do: "None"

  defp auth_secret_summary(%Identity{id: id}, ctx) do
    case Secrets.get_usage_for_slot("browsing_identity", id, "authentication") do
      {:ok, usage} ->
        case Secrets.get_metadata(ctx, usage.secret_id) do
          {:ok, meta} -> meta.name
          _ -> "Unknown secret"
        end

      {:error, _} ->
        "None"
    end
  end
end
