defmodule Contexla.Platform.Web.Secrets.SecretsLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Secrets

  @impl true
  def mount(_params, _session, socket) do
    ctx = socket.assigns.current_user_context

    {:ok,
     socket
     |> assign(:selected, nil)
     |> assign(:usages, [])
     |> assign(:create_form, nil)
     |> assign(:rotate_form, nil)
     |> load_secrets(ctx)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    ctx = socket.assigns.current_user_context

    socket =
      case socket.assigns.live_action do
        :index ->
          socket
          |> assign(:page_title, "Secrets")
          |> assign(:breadcrumbs, [%{label: "Secrets", href: nil}])
          |> assign(:selected, nil)
          |> assign(:usages, [])
          |> assign(:create_form, nil)
          |> assign(:rotate_form, nil)

        :new ->
          socket
          |> assign(:page_title, "New secret")
          |> assign(:breadcrumbs, [
            %{label: "Secrets", href: ~p"/secrets"},
            %{label: "New secret", href: nil}
          ])
          |> assign(
            :create_form,
            to_form(%{"name" => "", "description" => "", "value_json" => "{}"}, as: :secret)
          )
          |> assign(:selected, nil)
          |> assign(:usages, [])
          |> assign(:rotate_form, nil)

        :edit ->
          case Secrets.get_metadata(ctx, params["id"]) do
            {:ok, row} ->
              usages = Secrets.list_usages(ctx, params["id"])

              socket
              |> assign(:page_title, row.name)
              |> assign(:breadcrumbs, [
                %{label: "Secrets", href: ~p"/secrets"},
                %{label: row.name, href: nil}
              ])
              |> assign(:selected, row)
              |> assign(:usages, usages)
              |> assign(:create_form, nil)
              |> assign(
                :rotate_form,
                to_form(%{"version" => row.version, "value_json" => "{}"}, as: :rotate)
              )

            {:error, :not_found} ->
              socket
              |> put_flash(:error, "Secret not found")
              |> push_navigate(to: ~p"/secrets")
          end
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("create", %{"secret" => params}, socket) do
    ctx = socket.assigns.current_user_context
    {value_json, attrs} = Map.pop(params, "value_json", "{}")

    payload =
      case Jason.decode(value_json) do
        {:ok, map} when is_map(map) -> map
        _ -> nil
      end

    if is_nil(payload) do
      {:noreply, put_flash(socket, :error, "Value must be a valid JSON object")}
    else
      case Secrets.create(ctx, attrs, payload) do
        {:ok, _meta} ->
          {:noreply,
           socket
           |> put_flash(:info, "Secret created")
           |> push_navigate(to: ~p"/secrets")}

        {:error, changeset} ->
          {:noreply, assign(socket, :create_form, to_form(changeset, as: :secret))}
      end
    end
  end

  def handle_event("rotate", %{"rotate" => params}, socket) do
    ctx = socket.assigns.current_user_context
    id = socket.assigns.selected.id
    expected_version = String.to_integer(params["version"])
    value_json = Map.get(params, "value_json", "{}")

    payload =
      case Jason.decode(value_json) do
        {:ok, map} when is_map(map) -> map
        _ -> nil
      end

    if is_nil(payload) do
      {:noreply, put_flash(socket, :error, "Value must be a valid JSON object")}
    else
      case Secrets.replace_value(ctx, id, payload, expected_version) do
        {:ok, _} ->
          {:noreply,
           socket
           |> put_flash(:info, "Secret rotated")
           |> push_navigate(to: ~p"/secrets/#{id}/edit")}

        {:error, :version_conflict} ->
          {:noreply,
           put_flash(socket, :error, "Version conflict — another rotation happened concurrently")}

        {:error, _changeset} ->
          {:noreply, put_flash(socket, :error, "Rotation failed — check the value and try again")}
      end
    end
  end

  def handle_event("disable", %{"id" => id}, socket) do
    ctx = socket.assigns.current_user_context
    :ok = Secrets.disable(ctx, id)

    {:noreply,
     socket
     |> put_flash(:info, "Secret disabled")
     |> push_navigate(to: ~p"/secrets")}
  end

  def handle_event("enable", %{"id" => id}, socket) do
    ctx = socket.assigns.current_user_context
    :ok = Secrets.enable(ctx, id)

    {:noreply,
     socket
     |> put_flash(:info, "Secret enabled")
     |> push_navigate(to: ~p"/secrets/#{id}/edit")}
  end

  def handle_event("delete", %{"id" => id}, socket) do
    ctx = socket.assigns.current_user_context

    case Secrets.delete(ctx, id) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(:info, "Secret deleted")
         |> push_navigate(to: ~p"/secrets")}

      {:error, :has_usages} ->
        {:noreply,
         put_flash(socket, :error, "Cannot delete — this secret has active assignments")}
    end
  end

  defp load_secrets(socket, ctx) do
    assign(socket, :secrets, Secrets.list_metadata(ctx))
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
          <.header id="secrets-header" icon="hero-key">
            Secrets
            <:subtitle>Encrypted credentials available to connections and tools</:subtitle>
            <:actions>
              <UIButton.button
                :if={@live_action == :index}
                variant="primary"
                size="sm"
                navigate={~p"/secrets/new"}
              >
                <.icon name="hero-plus" class="size-4" /> New secret
              </UIButton.button>
              <UIButton.button
                :if={@live_action != :index}
                variant="ghost"
                size="sm"
                navigate={~p"/secrets"}
              >
                <.icon name="hero-arrow-left" class="size-4" /> All secrets
              </UIButton.button>
            </:actions>
          </.header>
        </:header>

        <%= case @live_action do %>
          <% :index -> %>
            <.index_view secrets={@secrets} />
          <% :new -> %>
            <.new_view form={@create_form} />
          <% :edit -> %>
            <.edit_view
              :if={@selected}
              secret={@selected}
              rotate_form={@rotate_form}
              usages={@usages}
            />
        <% end %>
      </.surface>
    </Layouts.app>
    """
  end

  # ── Index view ────────────────────────────────────────────────────────────────

  attr :secrets, :list, required: true

  defp index_view(assigns) do
    ~H"""
    <div>
      <.empty_state
        :if={@secrets == []}
        icon="hero-key"
        title="No secrets yet"
        description="Create a secret to store encrypted credentials for connections and tools."
      />
      <div :if={@secrets != []} class="overflow-hidden rounded-xl border border-border bg-surface">
        <div class="divide-y divide-border">
          <.link
            :for={s <- @secrets}
            navigate={~p"/secrets/#{s.id}/edit"}
            class="flex items-center gap-3 px-4 py-3 hover:bg-surface-raised"
          >
            <span class="grid size-8 shrink-0 place-items-center rounded-lg bg-surface-raised text-text-muted">
              <.icon name="hero-key" class="size-4" />
            </span>
            <div class="min-w-0 flex-1">
              <div class="flex flex-wrap items-center gap-1.5">
                <span class="truncate text-sm font-medium text-text">{s.name}</span>
                <.badge :if={s.disabled_at} variant="danger">disabled</.badge>
              </div>
              <div class="mt-0.5 flex gap-3 text-xs text-text-muted">
                <span :if={s.description}>{s.description}</span>
                <span>v{s.version}</span>
                <span :if={s.expires_at}>expires {Calendar.strftime(s.expires_at, "%Y-%m-%d")}</span>
              </div>
            </div>
            <.icon name="hero-chevron-right" class="size-4 shrink-0 text-text-muted" />
          </.link>
        </div>
      </div>
    </div>
    """
  end

  # ── New secret view ───────────────────────────────────────────────────────────

  attr :form, :any, required: true

  defp new_view(assigns) do
    ~H"""
    <.form for={@form} phx-submit="create">
      <.form_section
        title="Secret details"
        description="The value is encrypted at rest and cannot be retrieved after creation — only rotated."
      >
        <.input field={@form[:name]} type="text" label="Name" required />
        <.input field={@form[:description]} type="text" label="Description" placeholder="Optional" />
        <.input
          field={@form[:value_json]}
          type="textarea"
          label="Value (JSON object)"
          required
          placeholder="{&quot;username&quot;: &quot;api_user&quot;, &quot;password&quot;: &quot;...&quot;}"
        />
        <.input
          field={@form[:expires_at]}
          type="datetime-local"
          label="Expires at (optional)"
        />
        <:actions>
          <UIButton.button navigate={~p"/secrets"} variant="ghost" size="sm">Cancel</UIButton.button>
          <UIButton.button type="submit" variant="primary" size="sm">Create secret</UIButton.button>
        </:actions>
      </.form_section>
    </.form>
    """
  end

  # ── Edit secret view ──────────────────────────────────────────────────────────

  attr :secret, :map, required: true
  attr :rotate_form, :any, required: true
  attr :usages, :list, required: true

  defp edit_view(assigns) do
    ~H"""
    <div class="space-y-5">
      <div class="flex items-center gap-3">
        <span class="grid size-9 shrink-0 place-items-center rounded-lg bg-surface-raised text-text-muted">
          <.icon name="hero-key" class="size-5" />
        </span>
        <div>
          <div class="flex flex-wrap items-center gap-1.5">
            <span class="font-semibold text-text">{@secret.name}</span>
            <.badge :if={@secret.disabled_at} variant="danger">disabled</.badge>
          </div>
          <div class="mt-0.5 flex gap-3 text-xs text-text-muted">
            <span>Version {@secret.version}</span>
            <span :if={@secret.description}>{@secret.description}</span>
            <span :if={@secret.expires_at}>Expires {Calendar.strftime(@secret.expires_at, "%Y-%m-%d")}</span>
          </div>
        </div>
      </div>

      <%!-- Lifecycle controls --%>
      <div class="flex items-center justify-between gap-4 rounded-xl border border-border bg-surface px-5 py-4">
        <div>
          <p class="text-sm font-semibold text-text">
            {if @secret.disabled_at, do: "Secret is disabled", else: "Disable secret"}
          </p>
          <p class="mt-0.5 text-xs text-text-muted">
            {if @secret.disabled_at,
              do: "Re-enable to allow this secret to be used by connections and tools.",
              else: "Disabling prevents this secret from being used without deleting it."}
          </p>
        </div>
        <div class="flex gap-2">
          <UIButton.button
            :if={@secret.disabled_at}
            phx-click="enable"
            phx-value-id={@secret.id}
            variant="soft"
            size="sm"
          >
            Enable
          </UIButton.button>
          <UIButton.button
            :if={!@secret.disabled_at}
            phx-click="disable"
            phx-value-id={@secret.id}
            variant="soft"
            size="sm"
          >
            Disable
          </UIButton.button>
        </div>
      </div>

      <%!-- Rotate value --%>
      <.form for={@rotate_form} phx-submit="rotate">
        <input type="hidden" name="rotate[version]" value={@secret.version} />
        <.form_section
          title="Rotate value"
          description="Replace the encrypted value. The version counter increments on each rotation."
        >
          <.input
            field={@rotate_form[:value_json]}
            type="textarea"
            label="New value (JSON object)"
            placeholder="{&quot;username&quot;: &quot;api_user&quot;, &quot;password&quot;: &quot;...&quot;}"
          />
          <:actions>
            <UIButton.button type="submit" variant="primary" size="sm">Rotate</UIButton.button>
          </:actions>
        </.form_section>
      </.form>

      <%!-- Assignments --%>
      <.form_section
        title={"Assignments (#{length(@usages)})"}
        description="Resources currently using this secret."
      >
        <div :if={@usages == []} class="text-sm text-text-muted">No assignments yet.</div>
        <div :if={@usages != []} class="overflow-hidden rounded-xl border border-border">
          <table class="w-full text-sm">
            <thead>
              <tr class="border-b border-border text-left text-xs text-text-muted">
                <th class="px-4 py-2 font-medium">Resource type</th>
                <th class="px-4 py-2 font-medium">Resource ID</th>
                <th class="px-4 py-2 font-medium">Slot</th>
                <th class="px-4 py-2 font-medium">Assigned</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-border">
              <tr :for={u <- @usages}>
                <td class="px-4 py-2 font-mono text-xs text-text">{u.resource_type}</td>
                <td class="px-4 py-2 font-mono text-xs text-text-muted">{u.resource_id}</td>
                <td class="px-4 py-2 text-sm text-text">{u.slot}</td>
                <td class="px-4 py-2 text-xs text-text-muted">
                  {Calendar.strftime(u.inserted_at, "%Y-%m-%d")}
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </.form_section>

      <%!-- Delete --%>
      <div class="flex items-center justify-between gap-4 rounded-xl border border-border bg-surface px-5 py-4">
        <div>
          <p class="text-sm font-semibold text-text">Delete secret</p>
          <p class="mt-0.5 text-xs text-text-muted">
            Permanently removes this secret. Cannot be deleted while assignments exist.
          </p>
        </div>
        <UIButton.button
          phx-click="delete"
          phx-value-id={@secret.id}
          variant="danger"
          size="sm"
          data-confirm="Delete this secret? This cannot be undone."
        >
          Delete
        </UIButton.button>
      </div>
    </div>
    """
  end
end
