defmodule Contexla.Platform.Web.Execution.IdentitiesLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Applications
  alias Contexla.Platform.Browsing
  alias Contexla.Platform.Browsing.Profiles.Identity

  @impl true
  def mount(%{"instance_id" => instance_id}, _session, socket) do
    ctx = socket.assigns.current_user_context
    instance = Applications.get_instance!(ctx, instance_id)

    {:ok,
     socket
     |> assign(:instance, instance)
     |> assign(:editing, nil)
     |> assign(:form, nil)
     |> load_identities()}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    instance = socket.assigns.instance

    socket =
      case socket.assigns.live_action do
        :index ->
          socket
          |> assign(:page_title, "Execution Identities")
          |> assign(:breadcrumbs, [
            %{label: "Applications", href: "/applications"},
            %{label: instance.name, href: "/applications/#{instance.id}"},
            %{label: "Settings", href: "/applications/#{instance.id}/settings"},
            %{label: "Execution Identities", href: nil}
          ])
          |> assign(:editing, nil)
          |> assign(:form, nil)
          |> load_identities()

        :new ->
          socket
          |> assign(:page_title, "New Execution Identity")
          |> assign(:breadcrumbs, [
            %{label: "Applications", href: "/applications"},
            %{label: instance.name, href: "/applications/#{instance.id}"},
            %{label: "Settings", href: "/applications/#{instance.id}/settings"},
            %{label: "Execution Identities", href: "/applications/#{instance.id}/execution/identities"},
            %{label: "New", href: nil}
          ])
          |> assign(:editing, %Identity{instance_id: instance.id})
          |> assign(:form, to_form(Identity.changeset(%Identity{}, %{})))

        :edit ->
          case Browsing.get_identity_profile(params["id"]) do
            {:ok, identity} ->
              socket
              |> assign(:page_title, identity.name)
              |> assign(:breadcrumbs, [
                %{label: "Applications", href: "/applications"},
                %{label: instance.name, href: "/applications/#{instance.id}"},
                %{label: "Settings", href: "/applications/#{instance.id}/settings"},
                %{label: "Execution Identities", href: "/applications/#{instance.id}/execution/identities"},
                %{label: identity.name, href: nil}
              ])
              |> assign(:editing, identity)
              |> assign(:form, to_form(Identity.changeset(identity, %{})))

            {:error, _} ->
              push_navigate(socket, to: "/applications/#{instance.id}/execution/identities")
          end
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("validate", %{"identity" => attrs}, socket) do
    cs = Identity.changeset(socket.assigns.editing, attrs)
    {:noreply, assign(socket, :form, to_form(%{cs | action: :validate}))}
  end

  def handle_event("save", %{"identity" => attrs}, socket) do
    instance = socket.assigns.instance
    attrs = Map.put(attrs, "instance_id", instance.id)

    result =
      case socket.assigns.editing do
        %Identity{id: nil} -> Browsing.create_identity_profile(attrs)
        identity -> Browsing.update_identity_profile(identity, attrs)
      end

    case result do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:success, "Execution identity saved.")
         |> push_navigate(to: "/applications/#{instance.id}/execution/identities")}

      {:error, cs} ->
        {:noreply, assign(socket, :form, to_form(cs))}
    end
  end

  def handle_event("delete", %{"id" => id}, socket) do
    case Browsing.get_identity_profile(id) do
      {:ok, identity} ->
        Browsing.delete_identity_profile(identity)

        {:noreply,
         socket
         |> put_flash(:success, "Execution identity deleted.")
         |> load_identities()}

      {:error, _} ->
        {:noreply, socket}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_user_context={@current_user_context} current_path={@current_path} instances={@navigation_instances}>
      <.surface flash={assigns[:flash]}>
        <:header>
          <.header id="identities-header" icon="hero-identification">
            Execution Identities
            <:subtitle>Authentication credentials for accessing monitored websites</:subtitle>
            <:actions>
              <UIButton.button :if={@live_action == :index} variant="primary" size="sm" navigate={"/applications/#{@instance.id}/execution/identities/new"}>
                <.icon name="hero-plus" class="size-4" /> New identity
              </UIButton.button>
              <UIButton.button :if={@live_action != :index} variant="ghost" size="sm" navigate={"/applications/#{@instance.id}/execution/identities"}>
                <.icon name="hero-arrow-left" class="size-4" /> All identities
              </UIButton.button>
            </:actions>
          </.header>
        </:header>

        <div :if={@live_action == :index}>
          <div :if={@identities == []} class="rounded-lg border border-border bg-surface p-8 text-center text-sm text-text-muted">
            No execution identities yet. Create one to authenticate monitored website requests.
          </div>

          <div :if={@identities != []} class="divide-y divide-border rounded-lg border border-border">
            <div :for={identity <- @identities} class="flex items-center justify-between gap-3 px-4 py-3">
              <div class="min-w-0">
                <div class="flex items-center gap-2">
                  <span class="font-medium text-text">{identity.name}</span>
                  <span class={["rounded px-1.5 py-0.5 text-xs",
                    if(identity.mode == :trusted,
                      do: "bg-amber-100 text-amber-700",
                      else: "bg-surface-raised text-text-muted")]}>
                    {identity.mode}
                  </span>
                </div>
                <div class="mt-0.5 text-xs text-text-muted">
                  {identity_method_summary(identity.config)}
                </div>
              </div>
              <div class="flex shrink-0 items-center gap-2">
                <UIButton.button variant="ghost" size="xs" navigate={"/applications/#{@instance.id}/execution/identities/#{identity.id}/edit"}>
                  Edit
                </UIButton.button>
                <UIButton.button variant="ghost" size="xs" phx-click="delete" phx-value-id={identity.id} data-confirm="Delete this execution identity?">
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
              <.input type="select" field={@form[:mode]}
                options={[{"Visitor (normal public experience)", "visitor"}, {"Trusted (authenticated channel)", "trusted"}]} />
            </div>
            <fieldset class="rounded-lg border border-border p-4">
              <legend class="px-1 text-xs font-medium text-text-muted">Credentials</legend>
              <p class="mb-3 text-xs text-text-muted">
                Credential values are stored as opaque references and injected at execution time only.
                These fields accept reference keys, not raw values.
              </p>
              <div class="space-y-3">
                <div>
                  <label class="mb-1 block text-xs text-text-muted">Bearer token reference</label>
                  <input type="text" name="identity[config][bearer_token_ref]"
                    value={get_in(@form.data.config || %{}, ["bearer_token_ref"])}
                    placeholder="e.g. secrets.staging_bearer_token"
                    class="w-full rounded border border-border bg-surface-raised px-3 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />
                </div>
                <div class="grid grid-cols-2 gap-3">
                  <div>
                    <label class="mb-1 block text-xs text-text-muted">Basic auth username</label>
                    <input type="text" name="identity[config][basic_auth][username]"
                      value={get_in(@form.data.config || %{}, ["basic_auth", "username"])}
                      placeholder="username"
                      class="w-full rounded border border-border bg-surface-raised px-3 py-1.5 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />
                  </div>
                  <div>
                    <label class="mb-1 block text-xs text-text-muted">Password reference</label>
                    <input type="text" name="identity[config][basic_auth][password_ref]"
                      value={get_in(@form.data.config || %{}, ["basic_auth", "password_ref"])}
                      placeholder="secrets.staging_password"
                      class="w-full rounded border border-border bg-surface-raised px-3 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />
                  </div>
                </div>
                <div>
                  <label class="mb-1 block text-xs text-text-muted">Authorized origins</label>
                  <textarea name="identity[config][authorized_origins]"
                    rows="2"
                    placeholder={"https://staging.example.com:443\nhttps://api.example.com:443"}
                    class="w-full rounded border border-border bg-surface-raised px-3 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary"
                  >{(get_in(@form.data.config || %{}, ["authorized_origins"]) || []) |> Enum.join("\n")}</textarea>
                  <p class="mt-1 text-xs text-text-muted">One origin per line. Format: scheme + hostname + port (e.g. https://example.com:443).</p>
                </div>
              </div>
            </fieldset>
            <div class="flex gap-2">
              <UIButton.button type="submit" variant="primary" size="sm">Save identity</UIButton.button>
              <UIButton.button type="button" variant="ghost" size="sm" navigate={"/applications/#{@instance.id}/execution/identities"}>Cancel</UIButton.button>
            </div>
          </.form>
        </div>
      </.surface>
    </Layouts.app>
    """
  end

  defp load_identities(socket) do
    assign(socket, :identities, Browsing.list_identity_profiles(socket.assigns.instance.id))
  end

  defp identity_method_summary(%{"bearer_token_ref" => ref}) when is_binary(ref) and ref != "",
    do: "Bearer token"

  defp identity_method_summary(%{"basic_auth" => %{"username" => u}}) when is_binary(u) and u != "",
    do: "Basic auth — #{u}"

  defp identity_method_summary(_), do: "No credentials configured"
end
