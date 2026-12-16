defmodule Contexla.Platform.Web.NotificationsLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Notifications

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Notifications")
     |> assign(:groups, Notifications.list_groups())
     |> assign(:selected_group, nil)
     |> assign(:recipients, [])
     |> assign(:group_form_name, "")
     |> assign(:recipient_channel, "email")
     |> assign(:recipient_address, "")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} current_path={@current_path} instances={@navigation_instances}>
      <.surface flash={assigns[:flash]}>
        <:header>
          <.header id="notifications-header" icon="hero-bell">
            Notifications
            <:subtitle>Manage notification groups and their recipients</:subtitle>
          </.header>
        </:header>

        <div class="grid content-start gap-4 lg:grid-cols-3">
          <div class="lg:col-span-1">
            <.panel title="Groups" icon="hero-user-group">
              <div :if={@groups != []} class="mb-3 divide-y divide-border rounded-lg border border-border">
                <button
                  :for={g <- @groups}
                  phx-click="select_group"
                  phx-value-id={g.id}
                  class={"flex w-full items-center justify-between gap-2 px-3 py-2.5 text-left text-sm hover:bg-surface-muted #{if @selected_group && @selected_group.id == g.id, do: "bg-surface-muted font-medium text-primary"}"}
                >
                  <span class="truncate">{g.name}</span>
                  <.icon name="hero-chevron-right" class="size-4 shrink-0 text-text-muted" />
                </button>
              </div>
              <p :if={@groups == []} class="mb-3 text-sm text-text-muted">No groups yet.</p>

              <form phx-submit="create_group" class="flex gap-2">
                <input
                  type="text"
                  name="name"
                  value={@group_form_name}
                  placeholder="Group name"
                  required
                  class="min-w-0 flex-1 rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:border-primary focus:outline-none"
                />
                <UIButton.button type="submit" variant="soft" size="sm">Add</UIButton.button>
              </form>
            </.panel>
          </div>

          <div class="lg:col-span-2">
            <.panel
              :if={@selected_group}
              title={@selected_group.name}
              description={@selected_group.description}
              icon="hero-bell"
            >
              <div class="mb-4 flex items-center gap-2">
                <button
                  phx-click="delete_group"
                  phx-value-id={@selected_group.id}
                  data-confirm={"Delete group \"#{@selected_group.name}\"? This cannot be undone."}
                  class="ml-auto text-xs font-medium text-red-600 hover:text-red-700"
                >
                  Delete group
                </button>
              </div>

              <div :if={@recipients != []} class="mb-4 divide-y divide-border rounded-lg border border-border">
                <div :for={r <- @recipients} class="flex items-center justify-between gap-3 px-3 py-2.5 text-sm">
                  <div class="flex min-w-0 items-center gap-2">
                    <.icon
                      name={if r.channel == "email", do: "hero-envelope", else: "hero-link"}
                      class="size-4 shrink-0 text-text-muted"
                    />
                    <span class="truncate font-mono text-xs">{r.address}</span>
                  </div>
                  <div class="flex shrink-0 items-center gap-3">
                    <span :if={r.verified_at} class="rounded-full bg-emerald-100 px-2 py-0.5 text-xs font-medium text-emerald-700 dark:bg-emerald-950 dark:text-emerald-300">
                      Verified
                    </span>
                    <span :if={is_nil(r.verified_at)} class="rounded-full bg-amber-100 px-2 py-0.5 text-xs font-medium text-amber-700 dark:bg-amber-950 dark:text-amber-300">
                      Pending
                    </span>
                    <button
                      phx-click="remove_recipient"
                      phx-value-id={r.id}
                      class="text-xs font-medium text-red-600 hover:text-red-700"
                    >
                      Remove
                    </button>
                  </div>
                </div>
              </div>
              <p :if={@recipients == []} class="mb-4 text-sm text-text-muted">No recipients yet.</p>

              <form phx-submit="add_recipient" class="flex flex-wrap items-end gap-3">
                <div>
                  <label class="mb-1.5 block text-sm font-medium text-text-muted">Channel</label>
                  <select
                    name="channel"
                    phx-change="update_recipient_channel"
                    class="rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text focus:border-primary focus:outline-none"
                  >
                    <option value="email" selected={@recipient_channel == "email"}>Email</option>
                    <option value="webhook_url" selected={@recipient_channel == "webhook_url"}>Webhook URL</option>
                  </select>
                </div>
                <div class="flex-1">
                  <label class="mb-1.5 block text-sm font-medium text-text-muted">
                    {if @recipient_channel == "email", do: "Email address", else: "Webhook URL"}
                  </label>
                  <input
                    type={if @recipient_channel == "email", do: "email", else: "url"}
                    name="address"
                    value={@recipient_address}
                    placeholder={if @recipient_channel == "email", do: "someone@example.com", else: "https://..."}
                    required
                    class="w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:border-primary focus:outline-none"
                  />
                </div>
                <UIButton.button type="submit" variant="soft" size="sm">Add recipient</UIButton.button>
              </form>
              <p :if={@recipient_channel == "email"} class="mt-2 text-xs text-text-muted">
                A verification email will be sent. Only verified recipients receive notifications.
              </p>
            </.panel>

            <.panel :if={is_nil(@selected_group)} icon="hero-arrow-left">
              <p class="text-sm text-text-muted">Select a group on the left to manage its recipients.</p>
            </.panel>
          </div>
        </div>
      </.surface>
    </Layouts.app>
    """
  end

  @impl true
  def handle_event("create_group", %{"name" => name}, socket) do
    case Notifications.create_group(%{"name" => name}) do
      {:ok, _group} ->
        {:noreply,
         socket
         |> assign(:groups, Notifications.list_groups())
         |> assign(:group_form_name, "")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not create group.")}
    end
  end

  def handle_event("select_group", %{"id" => id}, socket) do
    case Notifications.fetch_group(id) do
      {:ok, group} ->
        {:noreply,
         socket
         |> assign(:selected_group, group)
         |> assign(:recipients, Notifications.list_recipients(group.id))
         |> assign(:recipient_channel, "email")
         |> assign(:recipient_address, "")}

      {:error, _} ->
        {:noreply, socket}
    end
  end

  def handle_event("delete_group", %{"id" => id}, socket) do
    with {:ok, group} <- Notifications.fetch_group(id),
         {:ok, _} <- Notifications.delete_group(group) do
      selected =
        if socket.assigns.selected_group && socket.assigns.selected_group.id == id,
          do: nil,
          else: socket.assigns.selected_group

      {:noreply,
       socket
       |> assign(:groups, Notifications.list_groups())
       |> assign(:selected_group, selected)
       |> assign(:recipients, if(selected, do: socket.assigns.recipients, else: []))}
    else
      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not delete group.")}
    end
  end

  def handle_event("add_recipient", _, %{assigns: %{selected_group: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("add_recipient", %{"channel" => channel, "address" => address}, socket) do
    group = socket.assigns.selected_group

    case Notifications.add_recipient(group.id, %{"channel" => channel, "address" => address}) do
      {:ok, _recipient} ->
        msg =
          if channel == "email",
            do: "Recipient added. A verification email has been sent.",
            else: "Webhook URL added."

        {:noreply,
         socket
         |> assign(:recipients, Notifications.list_recipients(group.id))
         |> assign(:recipient_address, "")
         |> put_flash(:info, msg)}

      {:error, changeset} ->
        error =
          Enum.map_join(changeset.errors, ", ", fn {field, {msg, _}} -> "#{field}: #{msg}" end)

        {:noreply, put_flash(socket, :error, "Could not add recipient: #{error}")}
    end
  end

  def handle_event("remove_recipient", %{"id" => id}, socket) do
    group = socket.assigns.selected_group
    Notifications.remove_recipient(id, group.id)

    {:noreply, assign(socket, :recipients, Notifications.list_recipients(group.id))}
  end

  def handle_event("update_recipient_channel", %{"channel" => channel}, socket) do
    {:noreply, assign(socket, :recipient_channel, channel)}
  end
end
