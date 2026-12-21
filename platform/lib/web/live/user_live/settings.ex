defmodule Contexla.Platform.Web.UserLive.Settings do
  use Contexla.Platform.Web, :live_view

  on_mount {Contexla.Platform.Web.UserAuth, :require_sudo_mode}

  alias Contexla.Platform.Accounts

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_user_context={@current_user_context} current_path={@current_path} instances={@navigation_instances}>
      <.surface>
        <:header>
          <.header id="account-settings-header" icon="hero-user-circle">
            Account settings
            <:subtitle>Manage the administrator email address and password</:subtitle>
            <:actions>
              <span class="hidden items-center gap-1.5 rounded-full bg-emerald-50 px-2.5 py-1 text-xs font-semibold text-emerald-700 dark:bg-emerald-950 dark:text-emerald-300 sm:inline-flex">
                <.icon name="hero-lock-closed" class="size-3.5" /> Re-authenticated
              </span>
            </:actions>
          </.header>
        </:header>

        <div class="grid gap-6 lg:grid-cols-2">
          <.panel
            title="API Tokens"
            description="Create personal access tokens for scripts and MCP clients."
            icon="hero-key"
            class="lg:col-span-2"
          >
            <div :if={@new_token_value} class="mb-4 flex items-start gap-3 rounded-lg border border-emerald-300 bg-emerald-50 p-3 dark:border-emerald-700 dark:bg-emerald-950">
              <.icon name="hero-check-circle" class="mt-0.5 size-5 shrink-0 text-emerald-600 dark:text-emerald-400" />
              <div class="min-w-0 flex-1">
                <p class="text-sm font-medium text-emerald-800 dark:text-emerald-200">Token created — copy it now, it won't be shown again.</p>
                <code class="mt-1 block break-all rounded bg-emerald-100 px-2 py-1 font-mono text-xs text-emerald-900 dark:bg-emerald-900 dark:text-emerald-100">{@new_token_value}</code>
              </div>
              <button phx-click="dismiss_token" class="shrink-0 text-emerald-600 hover:text-emerald-800 dark:text-emerald-400">
                <.icon name="hero-x-mark" class="size-4" />
              </button>
            </div>

            <div :if={@api_tokens != []} class="mb-4 divide-y divide-border rounded-lg border border-border">
              <div :for={t <- @api_tokens} class="flex items-center justify-between gap-3 px-3 py-2.5 text-sm">
                <div>
                  <span class="font-medium text-text">{t.name}</span>
                  <code class="ml-2 rounded bg-surface-muted px-1.5 py-0.5 font-mono text-xs text-text-muted">{t.prefix}…</code>
                </div>
                <div class="flex shrink-0 items-center gap-4 text-xs text-text-muted">
                  <span :if={t.last_used_at}>Used {Calendar.strftime(t.last_used_at, "%Y-%m-%d")}</span>
                  <span :if={is_nil(t.last_used_at)}>Never used</span>
                  <span :if={t.expires_at}>Expires {Calendar.strftime(t.expires_at, "%Y-%m-%d")}</span>
                  <button phx-click="revoke_token" phx-value-id={t.id} class="font-medium text-red-600 hover:text-red-700">Revoke</button>
                </div>
              </div>
            </div>
            <p :if={@api_tokens == []} class="mb-4 text-sm text-text-muted">No tokens yet.</p>

            <form phx-submit="create_token" class="flex flex-wrap items-end gap-3">
              <div class="flex-1">
                <label class="mb-1.5 block text-sm font-medium text-text-muted">Token name</label>
                <input type="text" name="name" placeholder="e.g. My script" required class="w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:border-primary focus:outline-none" />
              </div>
              <UIButton.button type="submit" variant="soft" size="sm">Create token</UIButton.button>
            </form>
          </.panel>
          <.panel
            title="Email address"
            description="Used to identify the installation administrator."
            icon="hero-envelope"
          >
            <.form
              for={@email_form}
              id="email_form"
              phx-submit="update_email"
              phx-change="validate_email"
            >
              <.input
                field={@email_form[:email]}
                type="email"
                label="Email"
                autocomplete="username"
                spellcheck="false"
                required
              />
              <div class="flex justify-end">
                <.button variant="primary" phx-disable-with="Changing...">Change Email</.button>
              </div>
            </.form>
          </.panel>

          <.panel
            title="Password"
            description="Choose a strong password for this administrator account."
            icon="hero-lock-closed"
          >
            <.form
              for={@password_form}
              id="password_form"
              action={~p"/users/update-password"}
              method="post"
              phx-change="validate_password"
              phx-submit="update_password"
              phx-trigger-action={@trigger_submit}
            >
              <input
                name={@password_form[:email].name}
                type="hidden"
                id="hidden_user_email"
                spellcheck="false"
                value={@current_email}
              />
              <.input
                field={@password_form[:password]}
                type="password"
                label="New password"
                autocomplete="new-password"
                spellcheck="false"
                required
              />
              <.input
                field={@password_form[:password_confirmation]}
                type="password"
                label="Confirm new password"
                autocomplete="new-password"
                spellcheck="false"
              />
              <div class="flex justify-end">
                <.button variant="primary" phx-disable-with="Saving...">Save Password</.button>
              </div>
            </.form>
          </.panel>
        </div>
      </.surface>
    </Layouts.app>
    """
  end

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    socket =
      case Accounts.update_user_email(socket.assigns.current_user_context.user, token) do
        {:ok, _user} ->
          put_flash(socket, :info, "Email changed successfully.")

        {:error, _} ->
          put_flash(socket, :error, "Email change link is invalid or it has expired.")
      end

    {:ok, push_navigate(socket, to: ~p"/users/settings")}
  end

  def mount(_params, _session, socket) do
    user = socket.assigns.current_user_context.user
    email_changeset = Accounts.change_user_email(user, %{}, validate_unique: false)
    password_changeset = Accounts.change_user_password(user, %{}, hash_password: false)

    socket =
      socket
      |> assign(:current_email, user.email)
      |> assign(:email_form, to_form(email_changeset))
      |> assign(:password_form, to_form(password_changeset))
      |> assign(:trigger_submit, false)
      |> assign(:api_tokens, Accounts.list_api_tokens(user.id))
      |> assign(:new_token_value, nil)

    {:ok, socket}
  end

  @impl true
  def handle_event("validate_email", params, socket) do
    %{"user" => user_params} = params

    email_form =
      socket.assigns.current_user_context.user
      |> Accounts.change_user_email(user_params, validate_unique: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, email_form: email_form)}
  end

  def handle_event("update_email", params, socket) do
    %{"user" => user_params} = params
    user = socket.assigns.current_user_context.user
    true = Accounts.sudo_mode?(user)

    case Accounts.change_user_email(user, user_params) do
      %{valid?: true} = changeset ->
        Accounts.deliver_user_update_email_instructions(
          Ecto.Changeset.apply_action!(changeset, :insert),
          user.email,
          &url(~p"/users/settings/confirm-email/#{&1}")
        )

        info = "A link to confirm your email change has been sent to the new address."
        {:noreply, socket |> put_flash(:info, info)}

      changeset ->
        {:noreply, assign(socket, :email_form, to_form(changeset, action: :insert))}
    end
  end

  def handle_event("validate_password", params, socket) do
    %{"user" => user_params} = params

    password_form =
      socket.assigns.current_user_context.user
      |> Accounts.change_user_password(user_params, hash_password: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, password_form: password_form)}
  end

  def handle_event("create_token", %{"name" => name}, socket) do
    user = socket.assigns.current_user_context.user

    case Accounts.create_api_token(user, name) do
      {:ok, raw_token, _record} ->
        {:noreply,
         socket
         |> assign(:api_tokens, Accounts.list_api_tokens(user.id))
         |> assign(:new_token_value, raw_token)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not create token.")}
    end
  end

  def handle_event("revoke_token", %{"id" => id}, socket) do
    user = socket.assigns.current_user_context.user
    Accounts.revoke_api_token(id, user.id)

    {:noreply,
     socket
     |> assign(:api_tokens, Accounts.list_api_tokens(user.id))
     |> assign(:new_token_value, nil)}
  end

  def handle_event("dismiss_token", _params, socket) do
    {:noreply, assign(socket, :new_token_value, nil)}
  end

  def handle_event("update_password", params, socket) do
    %{"user" => user_params} = params
    user = socket.assigns.current_user_context.user
    true = Accounts.sudo_mode?(user)

    case Accounts.change_user_password(user, user_params) do
      %{valid?: true} = changeset ->
        {:noreply, assign(socket, trigger_submit: true, password_form: to_form(changeset))}

      changeset ->
        {:noreply, assign(socket, password_form: to_form(changeset, action: :insert))}
    end
  end
end
