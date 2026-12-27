defmodule Contexla.Platform.Web.Admin.UsersLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Identity
  alias Contexla.Platform.Web.UserAuth

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:users, Identity.list_users())
     |> assign(:selected_user, nil)
     |> assign(:edit_form, nil)
     |> assign(:reset_form, nil)
     |> assign(:create_form, blank_create_form())}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    socket =
      case socket.assigns.live_action do
        :index ->
          socket
          |> assign(:page_title, "Users")
          |> assign(:breadcrumbs, [
            %{label: "Administration", href: "/admin"},
            %{label: "Users", href: nil}
          ])
          |> assign(:selected_user, nil)

        :new ->
          socket
          |> assign(:page_title, "New user")
          |> assign(:breadcrumbs, [
            %{label: "Administration", href: "/admin"},
            %{label: "Users", href: "/admin/users"},
            %{label: "New user", href: nil}
          ])
          |> assign(:selected_user, nil)
          |> assign(:create_form, blank_create_form())

        :edit ->
          user = Identity.get_user!(params["id"])

          socket
          |> assign(:page_title, user.name || user.email)
          |> assign(:breadcrumbs, [
            %{label: "Administration", href: "/admin"},
            %{label: "Users", href: "/admin/users"},
            %{label: user.name || user.email, href: nil}
          ])
          |> assign(:selected_user, user)
          |> assign(:edit_form, edit_form(user))
          |> assign(:reset_form, blank_reset_form())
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
          <.header id="admin-users-header" icon="hero-users">
            Users
            <:subtitle>Manage platform user accounts</:subtitle>
            <:actions>
              <UIButton.button
                :if={@live_action == :index}
                variant="primary"
                size="sm"
                navigate={~p"/admin/users/new"}
              >
                <.icon name="hero-plus" class="size-4" /> New user
              </UIButton.button>
              <UIButton.button
                :if={@live_action != :index}
                variant="primary"
                size="sm"
                navigate={~p"/admin/users"}
              >
                <.icon name="hero-arrow-left" class="size-4" /> All users
              </UIButton.button>
            </:actions>
          </.header>
        </:header>

        <%= case @live_action do %>
          <% :index -> %>
            <.index_view users={@users} />
          <% :new -> %>
            <.new_view form={@create_form} />
          <% :edit -> %>
            <.edit_view
              user={@selected_user}
              edit_form={@edit_form}
              reset_form={@reset_form}
              current_user_context={@current_user_context}
            />
        <% end %>
      </.surface>

      <%!-- Deactivate confirmation --%>
      <UIModal.modal
        :if={@selected_user && !@selected_user.deactivated_at}
        id="confirm-deactivate"
        size="sm"
      >
        <:header>Deactivate user</:header>
        Deactivate <strong class="text-text">{@selected_user.name || @selected_user.email}</strong>?
        This signs them out immediately and blocks logins until reactivated.
        <:footer>
          <UIButton.button
            variant="danger"
            phx-click={
              JS.push("deactivate_user") |> JS.hide(to: "#confirm-deactivate") |> JS.pop_focus()
            }
          >
            Deactivate
          </UIButton.button>
          <UIButton.button variant="soft" phx-click={UIModal.hide_modal("confirm-deactivate")}>Cancel</UIButton.button>
        </:footer>
      </UIModal.modal>

      <%!-- Reactivate confirmation --%>
      <UIModal.modal
        :if={@selected_user && @selected_user.deactivated_at}
        id="confirm-reactivate"
        size="sm"
      >
        <:header>Reactivate user</:header>
        Reactivate <strong class="text-text">{@selected_user.name || @selected_user.email}</strong>?
        This restores their access to the platform.
        <:footer>
          <UIButton.button phx-click={
            JS.push("reactivate_user") |> JS.hide(to: "#confirm-reactivate") |> JS.pop_focus()
          }>
            Reactivate
          </UIButton.button>
          <UIButton.button variant="soft" phx-click={UIModal.hide_modal("confirm-reactivate")}>Cancel</UIButton.button>
        </:footer>
      </UIModal.modal>

      <%!-- Transfer ownership confirmation --%>
      <UIModal.modal :if={@selected_user} id="confirm-transfer-ownership" size="sm">
        <:header>Transfer ownership</:header>
        Transfer installation ownership to <strong class="text-text">{@selected_user.name || @selected_user.email}</strong>?
        You will become a regular admin and cannot undo this yourself.
        <:footer>
          <UIButton.button
            variant="danger"
            phx-click={
              JS.push("transfer_ownership")
              |> JS.hide(to: "#confirm-transfer-ownership")
              |> JS.pop_focus()
            }
          >
            Transfer
          </UIButton.button>
          <UIButton.button variant="soft" phx-click={UIModal.hide_modal("confirm-transfer-ownership")}>Cancel</UIButton.button>
        </:footer>
      </UIModal.modal>
    </Layouts.app>
    """
  end

  # ── Index view ───────────────────────────────────────────────────────────────

  attr :users, :list, required: true

  defp index_view(assigns) do
    ~H"""
    <div class="overflow-hidden rounded-xl border border-border bg-surface">
      <.empty_state
        :if={@users == []}
        icon="hero-users"
        title="No users yet"
        description="Add the first user with the button above."
      />
      <div :if={@users != []} class="divide-y divide-border">
        <.link
          :for={user <- @users}
          navigate={~p"/admin/users/#{user.id}/edit"}
          class="flex items-center gap-3 px-4 py-3 hover:bg-surface-muted"
        >
          <span class="grid size-8 shrink-0 place-items-center rounded-lg bg-surface-raised text-text-muted">
            <.icon name="hero-user" class="size-4" />
          </span>
          <div class="min-w-0 flex-1">
            <div class="flex flex-wrap items-center gap-1.5">
              <span class={[
                "truncate text-sm font-medium",
                user.deactivated_at && "text-text-muted line-through",
                !user.deactivated_at && "text-text"
              ]}>
                {user.email}
              </span>
              <.badge variant={role_badge_variant(user.role)}>{user.role}</.badge>
              <.badge :if={user.is_owner} variant="warning">owner</.badge>
              <.badge :if={user.deactivated_at} variant="danger">deactivated</.badge>
              <.badge :if={!user.deactivated_at && user.must_change_password} variant="warning">
                must change password
              </.badge>
            </div>
            <p class="mt-0.5 truncate text-xs text-text-muted">
              {if user.name, do: "#{user.name} · "}joined {Calendar.strftime(
                user.inserted_at,
                "%Y-%m-%d"
              )}
            </p>
          </div>
          <.icon name="hero-chevron-right" class="size-4 shrink-0 text-text-muted" />
        </.link>
      </div>
    </div>
    """
  end

  # ── New user view ─────────────────────────────────────────────────────────────

  attr :form, :any, required: true

  defp new_view(assigns) do
    ~H"""
    <.form for={@form} phx-submit="create_user">
      <.form_section
        title="User details"
        description="The user will be required to change their password on first login."
      >
        <.input field={@form[:email]} type="email" label="Email" required />
        <.input field={@form[:name]} type="text" label="Full name" placeholder="Optional" />
        <.input
          field={@form[:role]}
          type="select"
          label="Role"
          options={[{"Operator", "operator"}, {"Admin", "admin"}]}
        />
        <.input field={@form[:password]} type="password" label="Temporary password" required />
        <.input
          field={@form[:password_confirmation]}
          type="password"
          label="Confirm password"
          required
        />
        <:actions>
          <UIButton.button navigate={~p"/admin/users"} variant="ghost" size="sm">Cancel</UIButton.button>
          <UIButton.button type="submit" variant="primary" size="sm">Add user</UIButton.button>
        </:actions>
      </.form_section>
    </.form>
    """
  end

  # ── Edit user view ────────────────────────────────────────────────────────────

  attr :user, :map, required: true
  attr :edit_form, :any, required: true
  attr :reset_form, :any, required: true
  attr :current_user_context, :map, required: true

  defp edit_view(assigns) do
    ~H"""
    <div class="space-y-5">
      <div class="flex items-center gap-3">
        <.icon name="hero-user" class="size-5 shrink-0 text-text-muted" />
        <div>
          <div class="flex flex-wrap items-center gap-1.5">
            <span class="font-semibold text-text">{@user.email}</span>
            <.badge variant={role_badge_variant(@user.role)}>{@user.role}</.badge>
            <.badge :if={@user.is_owner} variant="warning">owner</.badge>
            <.badge :if={@user.deactivated_at} variant="danger">deactivated</.badge>
            <.badge :if={!@user.deactivated_at && @user.must_change_password} variant="warning">
              must change password
            </.badge>
          </div>
          <p class="mt-0.5 text-xs text-text-muted">
            {if @user.name, do: "#{@user.name} · "}joined {Calendar.strftime(
              @user.inserted_at,
              "%Y-%m-%d"
            )}
          </p>
        </div>
      </div>

      <%!-- Profile --%>
      <.form for={@edit_form} phx-submit="update_user">
        <.form_section
          title="Profile"
          description="Update the full name and settings for this account."
        >
          <.input field={@edit_form[:name]} type="text" label="Full name" placeholder="Optional" />
          <.input
            :if={!@user.is_owner && @user.id != @current_user_context.user.id}
            field={@edit_form[:role]}
            type="select"
            label="Role"
            options={[{"Operator", "operator"}, {"Admin", "admin"}]}
          />
          <:actions>
            <UIButton.button type="submit" variant="primary" size="sm">Save changes</UIButton.button>
          </:actions>
        </.form_section>
      </.form>

      <%!-- Password reset --%>
      <.form for={@reset_form} phx-submit="reset_password">
        <.form_section
          title="Reset password"
          description="Set a new temporary password. The user must change it on next login."
        >
          <.input field={@reset_form[:password]} type="password" label="Temporary password" required />
          <.input
            field={@reset_form[:password_confirmation]}
            type="password"
            label="Confirm password"
            required
          />
          <:actions>
            <UIButton.button type="submit" variant="primary" size="sm">Set password</UIButton.button>
          </:actions>
        </.form_section>
      </.form>

      <%!-- Access control --%>
      <div
        :if={!@user.is_owner && @user.id != @current_user_context.user.id}
        class="flex items-center justify-between gap-4 rounded-xl border border-border bg-surface px-5 py-4"
      >
        <div>
          <p class="text-sm font-semibold text-text">
            {if @user.deactivated_at, do: "Reactivate account", else: "Deactivate account"}
          </p>
          <p class="mt-0.5 text-xs text-text-muted">
            {if @user.deactivated_at,
              do: "Restore this user's access to the platform.",
              else: "Signs the user out immediately and blocks logins until reactivated."}
          </p>
        </div>
        <UIButton.button
          :if={@user.deactivated_at}
          variant="primary"
          size="sm"
          phx-click={UIModal.show_modal("confirm-reactivate")}
        >
          Reactivate
        </UIButton.button>
        <UIButton.button
          :if={!@user.deactivated_at}
          variant="danger"
          size="sm"
          phx-click={UIModal.show_modal("confirm-deactivate")}
        >
          Deactivate
        </UIButton.button>
      </div>

      <%!-- Ownership transfer --%>
      <div
        :if={@current_user_context.is_owner && !@user.is_owner && @user.role == :admin}
        class="flex items-center justify-between gap-4 rounded-xl border border-border bg-surface px-5 py-4"
      >
        <div>
          <p class="text-sm font-semibold text-text">Transfer ownership</p>
          <p class="mt-0.5 text-xs text-text-muted">
            Make this user the installation owner. You will become a regular admin and cannot undo this yourself.
          </p>
        </div>
        <UIButton.button
          variant="danger"
          size="sm"
          phx-click={UIModal.show_modal("confirm-transfer-ownership")}
        >
          Transfer to {@user.name || @user.email}
        </UIButton.button>
      </div>
    </div>
    """
  end

  # ── Event handlers ────────────────────────────────────────────────────────────

  @impl true
  def handle_event("create_user", %{"user" => attrs}, socket) do
    case Identity.create_user(attrs) do
      {:ok, _user} ->
        {:noreply,
         socket
         |> assign(:users, Identity.list_users())
         |> put_flash(:success, "User added. They must change their password on first login.")
         |> push_navigate(to: ~p"/admin/users")}

      {:error, changeset} ->
        {:noreply,
         socket
         |> assign(:create_form, to_form(changeset, as: "user"))
         |> put_flash(:error, "Could not create user.")}
    end
  end

  def handle_event("update_user", %{"user" => attrs}, socket) do
    user = socket.assigns.selected_user
    ctx = socket.assigns.current_user_context

    with {:ok, user} <- Identity.update_user_name(user, attrs["name"]),
         {:ok, user} <- maybe_update_role(user, attrs["role"], ctx) do
      {:noreply,
       socket
       |> assign(:users, Identity.list_users())
       |> assign(:selected_user, user)
       |> assign(:edit_form, edit_form(user))
       |> put_flash(:success, "User updated.")}
    else
      {:error, :owner_protected} ->
        {:noreply, put_flash(socket, :error, "The owner's role cannot be changed.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not update user.")}
    end
  end

  def handle_event("reset_password", %{"reset" => attrs}, socket) do
    case Identity.reset_user_password(socket.assigns.selected_user, attrs) do
      {:ok, _user} ->
        {:noreply,
         socket
         |> assign(:reset_form, blank_reset_form())
         |> put_flash(:success, "Password reset. The user must change it on next login.")}

      {:error, changeset} ->
        {:noreply,
         socket
         |> assign(:reset_form, to_form(changeset, as: "reset"))
         |> put_flash(:error, "Could not reset password.")}
    end
  end

  def handle_event("deactivate_user", _params, socket) do
    user = socket.assigns.selected_user

    case Identity.deactivate_user(user) do
      {:ok, {deactivated, tokens}} ->
        UserAuth.disconnect_sessions(tokens)

        {:noreply,
         socket
         |> assign(:users, Identity.list_users())
         |> assign(:selected_user, deactivated)
         |> assign(:edit_form, edit_form(deactivated))
         |> put_flash(:success, "#{user.email} has been deactivated.")}

      {:error, :owner_protected} ->
        {:noreply, put_flash(socket, :error, "The owner account cannot be deactivated.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not deactivate user.")}
    end
  end

  def handle_event("reactivate_user", _params, socket) do
    user = socket.assigns.selected_user

    case Identity.reactivate_user(user) do
      {:ok, reactivated} ->
        {:noreply,
         socket
         |> assign(:users, Identity.list_users())
         |> assign(:selected_user, reactivated)
         |> assign(:edit_form, edit_form(reactivated))
         |> put_flash(:success, "#{user.email} has been reactivated.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not reactivate user.")}
    end
  end

  def handle_event("transfer_ownership", _params, socket) do
    owner = socket.assigns.current_user_context.user
    new_owner = socket.assigns.selected_user

    case Identity.transfer_ownership(owner, new_owner) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(:users, Identity.list_users())
         |> put_flash(:success, "Ownership transferred to #{new_owner.email}.")
         |> push_navigate(to: ~p"/admin/users")}

      {:error, :not_owner} ->
        {:noreply, put_flash(socket, :error, "Only the owner can transfer ownership.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not transfer ownership.")}
    end
  end

  # ── Helpers ───────────────────────────────────────────────────────────────────

  defp maybe_update_role(user, role_str, ctx) do
    can_change = !user.is_owner && user.id != ctx.user.id

    if can_change do
      new_role = String.to_existing_atom(role_str || "operator")
      if user.role != new_role, do: Identity.update_user_role(user, new_role), else: {:ok, user}
    else
      {:ok, user}
    end
  end

  defp edit_form(user) do
    to_form(%{"name" => user.name || "", "role" => to_string(user.role)}, as: "user")
  end

  defp blank_create_form do
    to_form(
      %{
        "name" => "",
        "email" => "",
        "password" => "",
        "password_confirmation" => "",
        "role" => "operator"
      },
      as: "user"
    )
  end

  defp blank_reset_form do
    to_form(%{"password" => "", "password_confirmation" => ""}, as: "reset")
  end

  defp role_badge_variant(:admin), do: "primary"
  defp role_badge_variant(_), do: "default"
end
