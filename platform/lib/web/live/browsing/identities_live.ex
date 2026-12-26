defmodule Contexla.Platform.Web.Browsing.IdentitiesLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.{Applications, Browsing, Credentials}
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
    attrs = Map.put(attrs, "authorized_instance_ids", Map.get(params, "authorized_instance_ids", []))
    cs = Identity.changeset(socket.assigns.editing, attrs)
    {:noreply, assign(socket, :form, to_form(%{cs | action: :validate}))}
  end

  def handle_event("save", %{"identity" => attrs} = params, socket) do
    authorized_instance_ids = Map.get(params, "authorized_instance_ids", [])
    attrs = Map.put(attrs, "authorized_instance_ids", authorized_instance_ids)
    identity = socket.assigns.editing
    existing_config = (identity && identity.config) || %{}
    resource_id = identity && identity.id

    attrs = coerce_credentials_to_refs(attrs, existing_config, resource_id, authorized_instance_ids)

    result =
      case identity do
        %Identity{id: nil} -> Browsing.create_identity_profile(attrs)
        identity -> Browsing.update_identity_profile(identity, attrs)
      end

    case result do
      {:ok, saved} ->
        # Keep credential authorization in sync when access control changes on existing identities
        if saved.id do
          Credentials.update_authorization_for_resource(
            "identity_profile",
            saved.id,
            authorized_instance_ids
          )
        end

        {:noreply,
         socket
         |> put_flash(:success, "Identity saved.")
         |> push_navigate(to: "/browsing/identities")}

      {:error, cs} ->
        {:noreply, assign(socket, :form, to_form(cs))}
    end
  end

  def handle_event("delete", %{"id" => id}, socket) do
    case Browsing.get_identity_profile(id) do
      {:ok, identity} ->
        Credentials.delete_for_resource("identity_profile", identity.id)
        Browsing.delete_identity_profile(identity)

        {:noreply,
         socket
         |> put_flash(:success, "Identity deleted.")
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
            Identities
            <:subtitle>Authentication credentials for browser-based executions</:subtitle>
            <:actions>
              <UIButton.button :if={@live_action == :index} variant="primary" size="sm" navigate="/browsing/identities/new">
                <.icon name="hero-plus" class="size-4" /> New identity
              </UIButton.button>
              <UIButton.button :if={@live_action != :index} variant="ghost" size="sm" navigate="/browsing/identities">
                <.icon name="hero-arrow-left" class="size-4" /> All identities
              </UIButton.button>
            </:actions>
          </.header>
        </:header>

        <BrowsingComponents.browsing_nav current_path={@current_path} />

        <div :if={@live_action == :index}>
          <div :if={@identities == []} class="rounded-lg border border-border bg-surface p-8 text-center text-sm text-text-muted">
            No identities yet. Create one to authenticate browser-based executions.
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
                  <span class={["rounded px-1.5 py-0.5 text-xs",
                    if(identity.access_mode == :shared,
                      do: "bg-green-50 text-green-700",
                      else: "bg-surface-raised text-text-muted")]}>
                    {identity.access_mode}
                  </span>
                </div>
                <div class="mt-0.5 text-xs text-text-muted">
                  {identity_method_summary(identity.config)}
                </div>
              </div>
              <div class="flex shrink-0 items-center gap-2">
                <UIButton.button variant="ghost" size="xs" navigate={"/browsing/identities/#{identity.id}/edit"}>
                  Edit
                </UIButton.button>
                <UIButton.button variant="ghost" size="xs" phx-click="delete" phx-value-id={identity.id} data-confirm="Delete this identity?">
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
            <BrowsingComponents.access_control form={@form} instances={@instances} />
            <fieldset class="rounded-lg border border-border p-4">
              <legend class="px-1 text-xs font-medium text-text-muted">Credentials</legend>
              <p class="mb-3 text-xs text-text-muted">
                Enter the actual credential value — it will be encrypted and stored securely.
                Leave blank to keep the existing secret.
              </p>
              <div class="space-y-3">
                <div>
                  <label class="mb-1 block text-xs text-text-muted">Bearer token</label>
                  <input type="password" name="identity[config][bearer_token_ref]"
                    value=""
                    placeholder={credential_placeholder(get_in(@form.data.config || %{}, ["bearer_token_ref"]))}
                    autocomplete="new-password"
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
                    <label class="mb-1 block text-xs text-text-muted">Password</label>
                    <input type="password" name="identity[config][basic_auth][password_ref]"
                      value=""
                      placeholder={credential_placeholder(get_in(@form.data.config || %{}, ["basic_auth", "password_ref"]))}
                      autocomplete="new-password"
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

  defp identity_method_summary(%{"bearer_token_ref" => ref}) when is_binary(ref) and ref != "",
    do: "Bearer token"

  defp identity_method_summary(%{"basic_auth" => %{"username" => u}}) when is_binary(u) and u != "",
    do: "Basic auth — #{u}"

  defp identity_method_summary(_), do: "No credentials configured"

  # Shows "Secret stored — leave blank to keep" if a ref already exists, otherwise
  # a generic entry prompt. The form always submits "" for password fields (the
  # actual values never round-trip through the browser).
  defp credential_placeholder(existing) when is_binary(existing) and existing != "",
    do: "Secret stored — leave blank to keep"

  defp credential_placeholder(_), do: "Enter value to store securely"

  # Intercepts credential text values in the config attrs, stores them via
  # Credentials.store, and replaces them with "$secret:<uuid>" refs. Blank
  # submissions keep the existing ref unchanged.
  defp coerce_credentials_to_refs(attrs, existing_config, resource_id, auth_ids) do
    config = attrs["config"] || %{}

    bearer_ref = resolve_credential_input(
      Map.get(config, "bearer_token_ref"),
      Map.get(existing_config, "bearer_token_ref"),
      "identity_profile", resource_id, "bearer_token", auth_ids
    )

    existing_basic_auth = Map.get(existing_config, "basic_auth") || %{}

    password_ref = resolve_credential_input(
      get_in(config, ["basic_auth", "password_ref"]),
      Map.get(existing_basic_auth, "password_ref"),
      "identity_profile", resource_id, "basic_auth_password", auth_ids
    )

    config = Map.put(config, "bearer_token_ref", bearer_ref)

    config =
      if Map.has_key?(config, "basic_auth") do
        update_in(config, ["basic_auth"], fn ba -> Map.put(ba || %{}, "password_ref", password_ref) end)
      else
        if password_ref, do: Map.put(config, "basic_auth", %{"password_ref" => password_ref}), else: config
      end

    Map.put(attrs, "config", config)
  end

  defp resolve_credential_input(value, existing_ref, resource_type, resource_id, key, auth_ids) do
    cond do
      is_nil(value) or value == "" ->
        existing_ref

      Credentials.ref?(value) ->
        # Already a ref — keep as-is (defensive; password fields always submit "")
        value

      true ->
        case Credentials.store(resource_type, resource_id, key, value,
               authorized_instance_ids: auth_ids
             ) do
          {:ok, ref} -> ref
          _ -> existing_ref
        end
    end
  end
end
