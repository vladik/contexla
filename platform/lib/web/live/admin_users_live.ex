defmodule Contexla.Platform.Web.AdminUsersLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Accounts
  alias Contexla.Platform.Web.UserAuth

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Users")
     |> assign(:users, Accounts.list_users())
     |> assign(:panel, :create)
     |> assign(:reset_target, nil)
     |> assign(:reset_form, nil)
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
                  class="flex items-start justify-between gap-3 py-3 text-sm"
                >
                  <div class="min-w-0 flex-1">
                    <div class="flex flex-wrap items-center gap-2">
                      <span class={"font-medium truncate #{if user.deactivated_at, do: "text-text-muted line-through", else: "text-text"}"}>
                        {user.email}
                      </span>
                      <span class={"inline-flex rounded-full px-2 py-0.5 text-[11px] font-medium #{if user.role == :admin, do: "bg-primary/10 text-primary", else: "bg-surface-raised text-text-muted"}"}>
                        {user.role}
                      </span>
                      <span :if={user.is_owner} class="inline-flex rounded-full bg-amber-500/10 px-2 py-0.5 text-[11px] font-medium text-amber-600">
                        owner
                      </span>
                      <span :if={user.deactivated_at} class="inline-flex rounded-full bg-red-500/10 px-2 py-0.5 text-[11px] font-medium text-red-600">
                        deactivated
                      </span>
                      <span :if={!user.deactivated_at && user.must_change_password} class="inline-flex rounded-full bg-warning/10 px-2 py-0.5 text-[11px] font-medium text-warning">
                        must change password
                      </span>
                    </div>
                    <p class="mt-0.5 text-xs text-text-muted">
                      Joined {Calendar.strftime(user.inserted_at, "%Y-%m-%d")}
                    </p>
                  </div>

                  <div class="flex shrink-0 flex-wrap items-center justify-end gap-x-3 gap-y-1 text-xs">
                    <template :if={!user.deactivated_at}>
                      <button
                        :if={!user.is_owner && user.id != @current_user_context.user.id}
                        phx-click="update_role"
                        phx-value-id={user.id}
                        phx-value-role={if user.role == :admin, do: "operator", else: "admin"}
                        class="font-medium text-text-muted hover:text-text"
                      >
                        {if user.role == :admin, do: "Make operator", else: "Make admin"}
                      </button>
                      <button
                        phx-click="show_reset_password"
                        phx-value-id={user.id}
                        class="font-medium text-text-muted hover:text-text"
                      >
                        Reset password
                      </button>
                      <button
                        :if={!user.is_owner}
                        phx-click="deactivate_user"
                        phx-value-id={user.id}
                        data-confirm={"Deactivate #{user.email}? They will be immediately signed out and cannot log in."}
                        class="font-medium text-red-600 hover:text-red-700"
                      >
                        Deactivate
                      </button>
                      <button
                        :if={@current_user_context.is_owner && !user.is_owner && user.role == :admin}
                        phx-click="transfer_ownership"
                        phx-value-id={user.id}
                        data-confirm={"Transfer ownership to #{user.email}? You will become a regular admin."}
                        class="font-medium text-amber-600 hover:text-amber-700"
                      >
                        Make owner
                      </button>
                    </template>

                    <template :if={user.deactivated_at}>
                      <button
                        phx-click="reactivate_user"
                        phx-value-id={user.id}
                        class="font-medium text-emerald-600 hover:text-emerald-700"
                      >
                        Reactivate
                      </button>
                      <button
                        phx-click="delete_user"
                        phx-value-id={user.id}
                        data-confirm={"Permanently delete #{user.email}? This cannot be undone."}
                        class="font-medium text-red-600 hover:text-red-700"
                      >
                        Delete
                      </button>
                    </template>
                  </div>
                </div>
              </div>
            </.panel>
          </div>

          <div>
            <.panel :if={@panel == :create} title="Add user" icon="hero-user-plus">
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

            <.panel :if={@panel == :reset_password} title="Reset password" icon="hero-key">
              <p class="mb-3 text-sm text-text-muted">
                Set a temporary password for
                <span class="font-medium text-text">{@reset_target.email}</span>.
                They must change it on next login.
              </p>
              <.form for={@reset_form} phx-submit="reset_password" class="space-y-3">
                <.input field={@reset_form[:password]} type="password" label="Temporary password" required />
                <.input
                  field={@reset_form[:password_confirmation]}
                  type="password"
                  label="Confirm password"
                  required
                />
                <div class="flex gap-2">
                  <UIButton.button type="submit" class="flex-1">Reset</UIButton.button>
                  <UIButton.button type="button" variant="soft" phx-click="cancel_reset">Cancel</UIButton.button>
                </div>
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

  def handle_event("show_reset_password", %{"id" => id}, socket) do
    user = Accounts.get_user!(id)

    {:noreply,
     socket
     |> assign(:panel, :reset_password)
     |> assign(:reset_target, user)
     |> assign(:reset_form, to_form(%{}, as: "reset"))}
  end

  def handle_event("cancel_reset", _params, socket) do
    {:noreply,
     socket
     |> assign(:panel, :create)
     |> assign(:reset_target, nil)
     |> assign(:reset_form, nil)}
  end

  def handle_event("reset_password", %{"reset" => attrs}, socket) do
    case Accounts.reset_user_password(socket.assigns.reset_target, attrs) do
      {:ok, _user} ->
        {:noreply,
         socket
         |> assign(:users, Accounts.list_users())
         |> assign(:panel, :create)
         |> assign(:reset_target, nil)
         |> assign(:reset_form, nil)
         |> put_flash(:info, "Password reset. The user must change it on next login.")}

      {:error, changeset} ->
        {:noreply,
         socket
         |> assign(:reset_form, to_form(changeset, as: "reset"))
         |> put_flash(:error, "Could not reset password.")}
    end
  end

  def handle_event("update_role", %{"id" => id, "role" => role_str}, socket) do
    role = String.to_existing_atom(role_str)
    user = Accounts.get_user!(id)

    case Accounts.update_user_role(user, role) do
      {:ok, _user} ->
        {:noreply,
         socket
         |> assign(:users, Accounts.list_users())
         |> put_flash(:info, "Role updated.")}

      {:error, :owner_protected} ->
        {:noreply, put_flash(socket, :error, "The owner role cannot be changed.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not update role.")}
    end
  end

  def handle_event("deactivate_user", %{"id" => id}, socket) do
    user = Accounts.get_user!(id)

    case Accounts.deactivate_user(user) do
      {:ok, {_user, tokens}} ->
        UserAuth.disconnect_sessions(tokens)

        {:noreply,
         socket
         |> assign(:users, Accounts.list_users())
         |> put_flash(:info, "#{user.email} has been deactivated.")}

      {:error, :owner_protected} ->
        {:noreply, put_flash(socket, :error, "The owner account cannot be deactivated.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not deactivate user.")}
    end
  end

  def handle_event("reactivate_user", %{"id" => id}, socket) do
    user = Accounts.get_user!(id)

    case Accounts.reactivate_user(user) do
      {:ok, _user} ->
        {:noreply,
         socket
         |> assign(:users, Accounts.list_users())
         |> put_flash(:info, "#{user.email} has been reactivated.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not reactivate user.")}
    end
  end

  def handle_event("delete_user", %{"id" => id}, socket) do
    user = Accounts.get_user!(id)

    case Accounts.delete_user(user) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(:users, Accounts.list_users())
         |> put_flash(:info, "User deleted.")}

      {:error, :owner_protected} ->
        {:noreply, put_flash(socket, :error, "The owner account cannot be deleted.")}

      {:error, :has_references} ->
        {:noreply,
         put_flash(socket, :error, "Cannot delete — this user has associated records. Deactivate instead.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not delete user.")}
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
