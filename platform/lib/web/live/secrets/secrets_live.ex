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
    <div class="max-w-4xl">
      <div class="flex items-center justify-between mb-6">
        <div>
          <h1 class="text-xl font-semibold">Secrets</h1>
          <p class="text-sm text-gray-500 mt-1">
            Encrypted credentials available to connections and tools.
          </p>
        </div>
        <UIButton.button navigate={~p"/secrets/new"} variant="primary" size="sm">New secret</UIButton.button>
      </div>

      <%= if @live_action == :new do %>
        <div class="bg-white border border-gray-200 rounded-lg p-6 mb-6">
          <h2 class="font-medium mb-4">Create secret</h2>
          <.form for={@create_form} phx-submit="create">
            <.input field={@create_form[:name]} type="text" label="Name" required />
            <.input field={@create_form[:description]} type="text" label="Description" />
            <.input
              field={@create_form[:value_json]}
              type="textarea"
              label="Value (JSON object)"
              required
              placeholder="{&quot;username&quot;: &quot;api_user&quot;, &quot;password&quot;: &quot;...&quot;}"
            />
            <.input
              field={@create_form[:expires_at]}
              type="datetime-local"
              label="Expires at (optional)"
            />
            <div class="flex gap-2 mt-4">
              <UIButton.button type="submit" variant="primary" size="sm">Create</UIButton.button>
              <UIButton.button navigate={~p"/secrets"} variant="ghost" size="sm">Cancel</UIButton.button>
            </div>
          </.form>
        </div>
      <% end %>

      <%= if @live_action == :edit and @selected do %>
        <div class="bg-white border border-gray-200 rounded-lg p-6 mb-6">
          <div class="flex items-start justify-between">
            <div>
              <h2 class="font-medium">{@selected.name}</h2>
              <p :if={@selected.description} class="text-sm text-gray-500">{@selected.description}</p>
              <div class="flex gap-4 mt-2 text-xs text-gray-400">
                <span>Version {@selected.version}</span>
                <span :if={@selected.disabled_at} class="text-red-500">Disabled</span>
                <span :if={@selected.expires_at}>Expires {@selected.expires_at}</span>
              </div>
            </div>
            <div class="flex gap-2">
              <%= if @selected.disabled_at do %>
                <UIButton.button
                  phx-click="enable"
                  phx-value-id={@selected.id}
                  variant="soft"
                  size="sm"
                >
                  Enable
                </UIButton.button>
              <% else %>
                <UIButton.button
                  phx-click="disable"
                  phx-value-id={@selected.id}
                  variant="soft"
                  size="sm"
                >
                  Disable
                </UIButton.button>
              <% end %>
              <UIButton.button
                phx-click="delete"
                phx-value-id={@selected.id}
                variant="danger"
                size="sm"
                data-confirm="Delete this secret? This cannot be undone."
              >
                Delete
              </UIButton.button>
            </div>
          </div>

          <div class="mt-6 border-t pt-4">
            <h3 class="text-sm font-medium mb-3">Rotate value</h3>
            <.form for={@rotate_form} phx-submit="rotate">
              <input type="hidden" name="rotate[version]" value={@selected.version} />
              <.input
                field={@rotate_form[:value_json]}
                type="textarea"
                label="New value (JSON object)"
                placeholder="{&quot;username&quot;: &quot;api_user&quot;, &quot;password&quot;: &quot;...&quot;}"
              />
              <UIButton.button type="submit" variant="primary" size="sm" class="mt-3">Rotate</UIButton.button>
            </.form>
          </div>

          <div class="mt-6 border-t pt-4">
            <h3 class="text-sm font-medium mb-3">
              Assignments ({length(@usages)})
            </h3>
            <%= if Enum.empty?(@usages) do %>
              <p class="text-sm text-gray-400">No assignments yet.</p>
            <% else %>
              <table class="w-full text-sm">
                <thead>
                  <tr class="text-left text-gray-500 border-b">
                    <th class="pb-2 pr-4">Resource type</th>
                    <th class="pb-2 pr-4">Resource ID</th>
                    <th class="pb-2 pr-4">Slot</th>
                    <th class="pb-2">Assigned</th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={u <- @usages} class="border-b border-gray-100">
                    <td class="py-2 pr-4 font-mono text-xs">{u.resource_type}</td>
                    <td class="py-2 pr-4 font-mono text-xs">{u.resource_id}</td>
                    <td class="py-2 pr-4">{u.slot}</td>
                    <td class="py-2 text-gray-400 text-xs">{u.inserted_at}</td>
                  </tr>
                </tbody>
              </table>
            <% end %>
          </div>
        </div>
      <% end %>

      <div class="bg-white border border-gray-200 rounded-lg divide-y divide-gray-100">
        <%= if Enum.empty?(@secrets) do %>
          <div class="p-8 text-center text-gray-400 text-sm">
            No secrets yet. Create one to get started.
          </div>
        <% else %>
          <div
            :for={s <- @secrets}
            class="flex items-center justify-between px-4 py-3 hover:bg-gray-50"
          >
            <div>
              <span class="font-medium text-sm">{s.name}</span>
              <span :if={s.description} class="ml-2 text-xs text-gray-400">{s.description}</span>
              <div class="flex gap-3 mt-0.5 text-xs text-gray-400">
                <span>v{s.version}</span>
                <span :if={s.disabled_at} class="text-red-500">disabled</span>
                <span :if={s.expires_at}>expires {s.expires_at}</span>
              </div>
            </div>
            <UIButton.button navigate={~p"/secrets/#{s.id}/edit"} variant="ghost" size="sm">
              Manage
            </UIButton.button>
          </div>
        <% end %>
      </div>
    </div>
    """
  end
end
