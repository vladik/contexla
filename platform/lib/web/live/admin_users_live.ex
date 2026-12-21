defmodule Contexla.Platform.Web.AdminUsersLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Accounts

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Users")
     |> assign(:users, Accounts.list_users())
     |> assign(:form, blank_form())}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_user_context={@current_user_context} current_path={@current_path} instances={@navigation_instances}>
      <.surface>
        <:header>
          <.header id="admin-users-header" icon="hero-users">
            Users
            <:subtitle>Manage platform user accounts</:subtitle>
          </.header>
        </:header>

        <div class="grid content-start gap-4 lg:grid-cols-3">
          <div class="lg:col-span-2">
            <.panel title="All users" icon="hero-user">
              <div :if={@users == []} class="py-2 text-sm text-text-muted">No users yet.</div>

              <div :if={@users != []} class="divide-y divide-border">
                <div
                  :for={user <- @users}
                  class="flex items-center justify-between gap-3 py-3 text-sm"
                >
                  <div class="min-w-0 flex-1">
                    <div class="flex items-center gap-2">
                      <span class="font-medium text-text truncate">{user.email}</span>
                      <span class={"inline-flex rounded-full px-2 py-0.5 text-[11px] font-medium #{if user.role == :admin, do: "bg-primary/10 text-primary", else: "bg-surface-raised text-text-muted"}"}>
                        {user.role}
                      </span>
                      <span :if={user.is_owner} class="inline-flex rounded-full bg-amber-500/10 px-2 py-0.5 text-[11px] font-medium text-amber-600">
                        owner
                      </span>
                      <span :if={user.must_change_password} class="inline-flex rounded-full bg-warning/10 px-2 py-0.5 text-[11px] font-medium text-warning">
                        must change password
                      </span>
                    </div>
                    <p class="mt-0.5 text-xs text-text-muted">
                      Joined {Calendar.strftime(user.inserted_at, "%Y-%m-%d")}
                    </p>
                  </div>
                  <div class="flex shrink-0 items-center gap-3">
                    <button
                      :if={@current_user_context.is_owner && !user.is_owner}
                      phx-click="transfer_ownership"
                      phx-value-id={user.id}
                      data-confirm={"Transfer ownership to #{user.email}? You will become a regular admin."}
                      class="text-xs font-medium text-amber-600 hover:text-amber-700"
                    >
                      Make owner
                    </button>
                    <button
                      :if={!user.is_owner}
                      phx-click="delete_user"
                      phx-value-id={user.id}
                      data-confirm={"Delete user #{user.email}? This cannot be undone."}
                      class="text-xs font-medium text-red-600 hover:text-red-700"
                    >
                      Delete
                    </button>
                  </div>
                </div>
              </div>
            </.panel>
          </div>

          <div>
            <.panel title="Add user" icon="hero-user-plus">
              <.form for={@form} phx-submit="create_user" class="space-y-3">
                <.input field={@form[:email]} type="email" label="Email" required />
                <.input field={@form[:password]} type="password" label="Temporary password" required />
                <.input
                  field={@form[:password_confirmation]}
                  type="password"
                  label="Confirm password"
                  required
                />
                <.input
                  field={@form[:role]}
                  type="select"
                  label="Role"
                  options={[{"Operator", "operator"}, {"Admin", "admin"}]}
                />
                <UIButton.button type="submit" class="w-full">Add user</UIButton.button>
              </.form>
            </.panel>
          </div>
        </div>
      </.surface>
    </Layouts.app>
    """
  end

  @impl true
  def handle_event("create_user", %{"user" => attrs}, socket) do
    case Accounts.create_user(attrs) do
      {:ok, _user} ->
        {:noreply,
         socket
         |> assign(:users, Accounts.list_users())
         |> assign(:form, blank_form())
         |> put_flash(:info, "User added. They must change their password on first login.")}

      {:error, changeset} ->
        {:noreply,
         socket
         |> assign(:form, to_form(changeset, as: "user"))
         |> put_flash(:error, "Could not create user.")}
    end
  end

  def handle_event("delete_user", %{"id" => id}, socket) do
    case Accounts.get_user!(id) do
      user ->
        case Accounts.delete_user(user) do
          {:ok, _} ->
            {:noreply,
             socket
             |> assign(:users, Accounts.list_users())
             |> put_flash(:info, "User deleted.")}

          {:error, :owner_protected} ->
            {:noreply, put_flash(socket, :error, "The owner account cannot be deleted.")}

          {:error, :last_admin} ->
            {:noreply, put_flash(socket, :error, "Cannot delete the last administrator.")}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, "Could not delete user.")}
        end
    end
  end

  def handle_event("transfer_ownership", %{"id" => id}, socket) do
    owner = socket.assigns.current_user_context.user
    new_owner = Accounts.get_user!(id)

    case Accounts.transfer_ownership(owner, new_owner) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(:users, Accounts.list_users())
         |> put_flash(:info, "Ownership transferred to #{new_owner.email}.")}

      {:error, :not_owner} ->
        {:noreply, put_flash(socket, :error, "Only the owner can transfer ownership.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not transfer ownership.")}
    end
  end

  defp blank_form do
    to_form(%{"email" => "", "password" => "", "password_confirmation" => "", "role" => "operator"},
      as: "user"
    )
  end
end
