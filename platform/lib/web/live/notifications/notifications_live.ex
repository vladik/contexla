defmodule Contexla.Platform.Web.Notifications.NotificationsLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Notifications

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:groups, Notifications.list_groups())
     |> assign(:selected_group, nil)
     |> assign(:recipients, [])
     |> assign(:recipient_channel, "email")
     |> assign(:recipient_address, "")
     |> assign(:new_webhook_secret, nil)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    socket =
      case socket.assigns.live_action do
        :index ->
          socket
          |> assign(:page_title, "Notifications")
          |> assign(:breadcrumbs, [%{label: "Notifications", href: nil}])
          |> assign(:groups, Notifications.list_groups())
          |> assign(:selected_group, nil)
          |> assign(:recipients, [])

        :new ->
          socket
          |> assign(:page_title, "New notification group")
          |> assign(:breadcrumbs, [
            %{label: "Notifications", href: "/notifications"},
            %{label: "New notification group", href: nil}
          ])
          |> assign(:selected_group, nil)

        :show ->
          case Notifications.fetch_group(params["id"]) do
            {:ok, group} ->
              socket
              |> assign(:page_title, group.name)
              |> assign(:breadcrumbs, [
                %{label: "Notifications", href: "/notifications"},
                %{label: group.name, href: nil}
              ])
              |> assign(:selected_group, group)
              |> assign(
                :recipients,
                Notifications.list_recipients(socket.assigns.current_user_context, group.id)
              )
              |> assign(:recipient_channel, "email")
              |> assign(:recipient_address, "")
              |> assign(:new_webhook_secret, nil)

            {:error, _} ->
              push_navigate(socket, to: ~p"/notifications")
          end
      end

    {:noreply, socket}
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
          <.header id="notifications-header" icon="hero-bell">
            Notifications
            <:subtitle>Manage notification groups and their recipients</:subtitle>
            <:actions>
              <UIButton.button
                :if={@live_action == :index}
                variant="primary"
                size="sm"
                navigate={~p"/notifications/new"}
              >
                <.icon name="hero-plus" class="size-4" /> New notification group
              </UIButton.button>
              <UIButton.button
                :if={@live_action != :index}
                variant="ghost"
                size="sm"
                navigate={~p"/notifications"}
              >
                <.icon name="hero-arrow-left" class="size-4" /> All notification groups
              </UIButton.button>
            </:actions>
          </.header>
        </:header>

        <%= case @live_action do %>
          <% :index -> %>
            <.index_view groups={@groups} />
          <% :new -> %>
            <.new_view />
          <% :show -> %>
            <.show_view
              group={@selected_group}
              recipients={@recipients}
              recipient_channel={@recipient_channel}
              recipient_address={@recipient_address}
              new_webhook_secret={@new_webhook_secret}
            />
        <% end %>
      </.surface>

      <UIModal.modal :if={@selected_group} id="confirm-delete-group" size="sm">
        <:header>Delete notification group</:header>
        Delete <strong class="text-text">{@selected_group.name}</strong>? This cannot be undone.
        Any scheduled operations or webhook triggers using this notification group will stop sending notifications.
        <:footer>
          <UIButton.button
            variant="danger"
            phx-click={
              JS.push("delete_group", value: %{"id" => @selected_group.id})
              |> JS.hide(to: "#confirm-delete-group")
              |> JS.pop_focus()
            }
          >
            Delete
          </UIButton.button>
          <UIButton.button variant="soft" phx-click={UIModal.hide_modal("confirm-delete-group")}>Cancel</UIButton.button>
        </:footer>
      </UIModal.modal>
    </Layouts.app>
    """
  end

  # ── Index view ────────────────────────────────────────────────────────────────

  attr :groups, :list, required: true

  defp index_view(assigns) do
    ~H"""
    <div>
      <.empty_state
        :if={@groups == []}
        icon="hero-bell"
        title="No notification groups yet"
        description="Create a notification group to start routing notifications to recipients."
      />
      <div :if={@groups != []} class="overflow-hidden rounded-xl border border-border bg-surface">
        <div class="divide-y divide-border">
          <.link
            :for={g <- @groups}
            navigate={~p"/notifications/#{g.id}"}
            class="flex items-center gap-3 px-4 py-3 hover:bg-surface-raised"
          >
            <span class="grid size-8 shrink-0 place-items-center rounded-lg bg-surface-raised text-text-muted">
              <.icon name="hero-user-group" class="size-4" />
            </span>
            <div class="min-w-0 flex-1">
              <span class="block truncate text-sm font-medium text-text">{g.name}</span>
              <p :if={g.description} class="mt-0.5 truncate text-xs text-text-muted">
                {g.description}
              </p>
            </div>
            <.icon name="hero-chevron-right" class="size-4 shrink-0 text-text-muted" />
          </.link>
        </div>
      </div>
    </div>
    """
  end

  # ── New group view ────────────────────────────────────────────────────────────

  defp new_view(assigns) do
    ~H"""
    <form phx-submit="create_group">
      <.form_section
        title="Group details"
        description="Notification groups route alerts to one or more recipients."
      >
        <.input name="name" type="text" label="Name" value="" required />
        <.input name="description" type="text" label="Description" value="" placeholder="Optional" />
        <:actions>
          <UIButton.button navigate={~p"/notifications"} variant="ghost" size="sm">Cancel</UIButton.button>
          <UIButton.button type="submit" variant="primary" size="sm">Create group</UIButton.button>
        </:actions>
      </.form_section>
    </form>
    """
  end

  # ── Show/manage group view ────────────────────────────────────────────────────

  attr :group, :map, required: true
  attr :recipients, :list, required: true
  attr :recipient_channel, :string, required: true
  attr :recipient_address, :string, required: true
  attr :new_webhook_secret, :string, default: nil

  defp show_view(assigns) do
    ~H"""
    <div class="space-y-5">
      <div class="flex items-center gap-3">
        <span class="grid size-9 shrink-0 place-items-center rounded-lg bg-surface-raised text-text-muted">
          <.icon name="hero-user-group" class="size-5" />
        </span>
        <div>
          <span class="block font-semibold text-text">{@group.name}</span>
          <p :if={@group.description} class="mt-0.5 text-xs text-text-muted">{@group.description}</p>
        </div>
      </div>

      <form phx-submit="update_group">
        <.form_section
          title="Group details"
          description="Update the name and description for this group."
        >
          <.input name="name" type="text" label="Name" value={@group.name} required />
          <.input
            name="description"
            type="text"
            label="Description"
            value={@group.description || ""}
            placeholder="Optional"
          />
          <:actions>
            <UIButton.button type="submit" variant="primary" size="sm">Save changes</UIButton.button>
          </:actions>
        </.form_section>
      </form>

      <form phx-submit="add_recipient">
        <.form_section title="Add recipient">
          <div class="grid grid-cols-1 gap-3 sm:grid-cols-2">
            <.input
              name="channel"
              type="select"
              label="Channel"
              value={@recipient_channel}
              options={[{"Email", "email"}, {"Webhook URL", "webhook_url"}]}
              phx-change="update_recipient_channel"
            />
            <.input
              name="address"
              type={if @recipient_channel == "email", do: "email", else: "url"}
              label={if @recipient_channel == "email", do: "Email address", else: "Webhook URL"}
              value={@recipient_address}
              placeholder={
                if @recipient_channel == "email", do: "someone@example.com", else: "https://..."
              }
              required
            />
          </div>
          <:actions>
            <UIButton.button type="submit" variant="primary" size="sm">Add recipient</UIButton.button>
          </:actions>
        </.form_section>
      </form>

      <div
        :if={@new_webhook_secret}
        class="rounded-xl border border-warning bg-warning/10 px-4 py-3 text-sm"
      >
        <p class="font-semibold text-text">Signing secret — copy it now</p>
        <p class="mt-0.5 text-xs text-text-muted">
          This is shown once. Share it with the webhook recipient to enable HMAC-SHA256 signature verification.
        </p>
        <code class="mt-2 block break-all font-mono text-xs text-text">{@new_webhook_secret}</code>
      </div>

      <.form_section
        title="Recipients"
        description="Channels that receive notifications from this group."
      >
        <div :if={@recipients == []} class="text-sm text-text-muted">No recipients yet.</div>
        <div :if={@recipients != []} class="divide-y divide-border rounded-xl border border-border">
          <div :for={r <- @recipients} class="flex items-center justify-between gap-3 px-4 py-3">
            <div class="flex min-w-0 items-center gap-2">
              <.icon
                name={if r.channel == "email", do: "hero-envelope", else: "hero-link"}
                class="size-4 shrink-0 text-text-muted"
              />
              <span class="truncate font-mono text-xs text-text">{r.address}</span>
              <.badge>{r.channel}</.badge>
              <span :if={r.signing_prefix} class="font-mono text-xs text-text-muted">{r.signing_prefix}…</span>
            </div>
            <button
              phx-click="remove_recipient"
              phx-value-id={r.id}
              class="shrink-0 text-xs font-medium text-danger hover:underline"
            >
              Remove
            </button>
          </div>
        </div>
      </.form_section>

      <div class="flex items-center justify-between gap-4 rounded-xl border border-border bg-surface px-5 py-4">
        <div>
          <p class="text-sm font-semibold text-text">Delete group</p>
          <p class="mt-0.5 text-xs text-text-muted">
            Permanently removes this group and all its recipients.
          </p>
        </div>
        <UIButton.button
          variant="danger"
          size="sm"
          phx-click={UIModal.show_modal("confirm-delete-group")}
        >
          Delete group
        </UIButton.button>
      </div>
    </div>
    """
  end

  # ── Event handlers ────────────────────────────────────────────────────────────

  @impl true
  def handle_event("create_group", %{"name" => name} = attrs, socket) do
    case Notifications.create_group(socket.assigns.current_user_context, %{
           "name" => name,
           "description" => attrs["description"]
         }) do
      {:ok, group} ->
        {:noreply, push_navigate(socket, to: ~p"/notifications/#{group.id}")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not create group.")}
    end
  end

  def handle_event("update_group", attrs, socket) do
    group = socket.assigns.selected_group

    case Notifications.update_group(socket.assigns.current_user_context, group, attrs) do
      {:ok, updated} ->
        {:noreply,
         socket
         |> assign(:selected_group, updated)
         |> assign(:breadcrumbs, [
           %{label: "Notifications", href: "/notifications"},
           %{label: updated.name, href: nil}
         ])
         |> assign(:groups, Notifications.list_groups())
         |> put_flash(:success, "Group updated.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not update group.")}
    end
  end

  def handle_event("delete_group", %{"id" => id}, socket) do
    with {:ok, group} <- Notifications.fetch_group(id),
         {:ok, _} <- Notifications.delete_group(socket.assigns.current_user_context, group) do
      {:noreply, push_navigate(socket, to: ~p"/notifications")}
    else
      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not delete group.")}
    end
  end

  def handle_event("add_recipient", %{"channel" => channel, "address" => address}, socket) do
    group = socket.assigns.selected_group

    case Notifications.add_recipient(socket.assigns.current_user_context, group.id, %{
           "channel" => channel,
           "address" => address
         }) do
      {:ok, raw_secret, _recipient} ->
        {:noreply,
         socket
         |> assign(
           :recipients,
           Notifications.list_recipients(socket.assigns.current_user_context, group.id)
         )
         |> assign(:recipient_address, "")
         |> assign(:new_webhook_secret, raw_secret)
         |> put_flash(:success, "Recipient added.")}

      {:error, %Ecto.Changeset{} = changeset} ->
        error =
          Enum.map_join(changeset.errors, ", ", fn {field, {msg, _}} -> "#{field}: #{msg}" end)

        {:noreply, put_flash(socket, :error, "Could not add recipient: #{error}")}

      {:error, :invalid_webhook_url} ->
        {:noreply, put_flash(socket, :error, "Enter a valid HTTP or HTTPS webhook URL.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not add recipient.")}
    end
  end

  def handle_event("remove_recipient", %{"id" => id}, socket) do
    group = socket.assigns.selected_group

    case Notifications.remove_recipient(socket.assigns.current_user_context, id, group.id) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(
           :recipients,
           Notifications.list_recipients(socket.assigns.current_user_context, group.id)
         )
         |> put_flash(:success, "Recipient removed.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not remove recipient.")}
    end
  end

  def handle_event("update_recipient_channel", %{"channel" => channel}, socket) do
    {:noreply, assign(socket, :recipient_channel, channel)}
  end
end
