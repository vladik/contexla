defmodule Contexla.Platform.Web.Identity.SettingsLive do
  use Contexla.Platform.Web, :live_view

  on_mount {Contexla.Platform.Web.UserAuth, :require_sudo_mode}

  alias Contexla.Platform.Identity

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user_context.user
    password_changeset = Identity.change_user_password(user, %{}, hash_password: false)

    {:ok,
     socket
     |> assign(:password_form, to_form(password_changeset))
     |> assign(:trigger_submit, false)
     |> assign(:breadcrumbs, [%{label: "Account settings", href: nil}])
     |> assign(:api_tokens, Identity.list_api_tokens(user.id))
     |> assign(:new_token_value, nil)}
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
          <.header id="account-settings-header" icon="hero-user-circle">
            Account settings
            <:subtitle>Manage your password and API tokens</:subtitle>
            <:actions>
              <span class="hidden items-center gap-1.5 rounded-full bg-emerald-50 px-2.5 py-1 text-xs font-semibold text-emerald-700 dark:bg-emerald-950 dark:text-emerald-300 sm:inline-flex">
                <.icon name="hero-lock-closed" class="size-3.5" /> Re-authenticated
              </span>
            </:actions>
          </.header>
        </:header>

        <div class="mx-auto max-w-2xl space-y-5">
          <%!-- Password --%>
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
              value={@current_user_context.user.email}
            />
            <.form_section
              title="Password"
              description="Choose a strong password. You are in sudo mode — your current session was recently verified."
            >
              <div class="grid gap-4 sm:grid-cols-2">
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
              </div>
              <:actions>
                <UIButton.button
                  type="submit"
                  variant="primary"
                  size="sm"
                  phx-disable-with="Saving..."
                >Save password</UIButton.button>
              </:actions>
            </.form_section>
          </.form>

          <%!-- API Tokens --%>
          <.form_section
            title="API Tokens"
            description="Create personal access tokens for scripts and MCP clients. Tokens are shown once at creation."
          >
            <%!-- New token banner --%>
            <div
              :if={@new_token_value}
              class="flex items-start gap-3 rounded-lg border border-emerald-300 bg-emerald-50 p-3 dark:border-emerald-700 dark:bg-emerald-950"
            >
              <.icon
                name="hero-check-circle"
                class="mt-0.5 size-5 shrink-0 text-emerald-600 dark:text-emerald-400"
              />
              <div class="min-w-0 flex-1">
                <p class="text-sm font-medium text-emerald-800 dark:text-emerald-200">
                  Token created — copy it now, it won't be shown again.
                </p>
                <code class="mt-1 block break-all rounded bg-emerald-100 px-2 py-1 font-mono text-xs text-emerald-900 dark:bg-emerald-900 dark:text-emerald-100">
                  {@new_token_value}
                </code>
              </div>
              <button
                phx-click="dismiss_token"
                class="shrink-0 text-emerald-600 hover:text-emerald-800 dark:text-emerald-400"
              >
                <.icon name="hero-x-mark" class="size-4" />
              </button>
            </div>

            <%!-- Token list --%>
            <div
              :if={@api_tokens != []}
              class="divide-y divide-border rounded-xl border border-border"
            >
              <div
                :for={t <- @api_tokens}
                class="flex items-center justify-between gap-3 px-3 py-2.5 text-sm"
              >
                <div>
                  <span class="font-medium text-text">{t.name}</span>
                  <code class="ml-2 rounded bg-surface-muted px-1.5 py-0.5 font-mono text-xs text-text-muted">
                    {t.prefix}…
                  </code>
                </div>
                <div class="flex shrink-0 items-center gap-4 text-xs text-text-muted">
                  <span :if={t.last_used_at}>Used {Calendar.strftime(t.last_used_at, "%Y-%m-%d")}</span>
                  <span :if={is_nil(t.last_used_at)}>Never used</span>
                  <span :if={t.expires_at}>Expires {Calendar.strftime(t.expires_at, "%Y-%m-%d")}</span>
                  <UIButton.button
                    phx-click="revoke_token"
                    phx-value-id={t.id}
                    variant="danger-ghost"
                    size="sm"
                  >
                    Revoke
                  </UIButton.button>
                </div>
              </div>
            </div>
            <p :if={@api_tokens == []} class="text-sm text-text-muted">No tokens yet.</p>

            <%!-- Create token --%>
            <form phx-submit="create_token" class="flex flex-wrap items-end gap-3">
              <div class="flex-1">
                <label class="mb-1.5 block text-sm font-medium text-text-muted">Token name</label>
                <input
                  type="text"
                  name="name"
                  placeholder="e.g. CI script"
                  required
                  class="w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:border-primary focus:outline-none"
                />
              </div>
              <UIButton.button type="submit" variant="primary" size="sm">Create token</UIButton.button>
            </form>
          </.form_section>
        </div>
      </.surface>
    </Layouts.app>
    """
  end

  @impl true
  def handle_event("validate_password", params, socket) do
    %{"user" => user_params} = params

    password_form =
      socket.assigns.current_user_context.user
      |> Identity.change_user_password(user_params, hash_password: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, password_form: password_form)}
  end

  def handle_event("update_password", params, socket) do
    %{"user" => user_params} = params
    user = socket.assigns.current_user_context.user
    true = Identity.sudo_mode?(user)

    case Identity.change_user_password(user, user_params) do
      %{valid?: true} = changeset ->
        {:noreply, assign(socket, trigger_submit: true, password_form: to_form(changeset))}

      changeset ->
        {:noreply, assign(socket, password_form: to_form(changeset, action: :insert))}
    end
  end

  def handle_event("create_token", %{"name" => name}, socket) do
    user = socket.assigns.current_user_context.user

    case Identity.create_api_token(user, name) do
      {:ok, raw_token, _record} ->
        {:noreply,
         socket
         |> assign(:api_tokens, Identity.list_api_tokens(user.id))
         |> assign(:new_token_value, raw_token)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not create token.")}
    end
  end

  def handle_event("revoke_token", %{"id" => id}, socket) do
    user = socket.assigns.current_user_context.user
    Identity.revoke_api_token(id, user.id)

    {:noreply,
     socket
     |> assign(:api_tokens, Identity.list_api_tokens(user.id))
     |> assign(:new_token_value, nil)}
  end

  def handle_event("dismiss_token", _params, socket) do
    {:noreply, assign(socket, :new_token_value, nil)}
  end
end
