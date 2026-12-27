defmodule Contexla.Platform.Web.Identity.ResetPasswordLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Identity

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    case Identity.get_user_by_reset_token(token) do
      nil ->
        {:ok,
         socket
         |> put_flash(:error, "That reset link is invalid or has expired.")
         |> redirect(to: ~p"/users/forgot-password")}

      user ->
        form = to_form(%{"password" => "", "password_confirmation" => ""}, as: "user")
        {:ok, assign(socket, token: token, user: user, form: form)}
    end
  end

  @impl true
  def handle_event("submit", %{"user" => attrs}, socket) do
    case Identity.reset_password_via_token(socket.assigns.token, attrs) do
      {:ok, _user} ->
        {:noreply,
         socket
         |> put_flash(:success, "Password reset. You can now log in with your new password.")
         |> redirect(to: ~p"/users/log-in")}

      {:error, :invalid_or_expired_token} ->
        {:noreply,
         socket
         |> put_flash(:error, "That reset link is invalid or has expired.")
         |> redirect(to: ~p"/users/forgot-password")}

      {:error, changeset} ->
        {:noreply, assign(socket, form: to_form(changeset, as: "user"))}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_user_context={@current_user_context}>
      <main class="min-h-dvh bg-[#0f1330] text-text">
        <div class="grid min-h-dvh w-full lg:grid-cols-2">
          <section class="flex min-h-dvh flex-col bg-surface px-6 py-7 sm:px-10 lg:px-14 xl:px-20">
            <header class="flex items-center justify-between gap-4">
              <a href="/" class="flex items-center gap-3">
                <Layouts.brand_mark class="size-9" />
                <span class="font-display text-xl font-semibold tracking-[-0.02em]">Contexla</span>
              </a>
            </header>

            <div class="flex flex-1 items-center py-12">
              <div class="mx-auto w-full max-w-[430px]">
                <div class="mb-9">
                  <p class="mb-3 text-sm font-semibold text-[#5842f6]">Account recovery</p>
                  <h1 class="font-display text-[2.45rem] leading-[1.08] font-semibold tracking-[-0.04em] sm:text-5xl">
                    Set a new password
                  </h1>
                  <p class="mt-4 max-w-sm text-[1.05rem] leading-7 text-text-muted">
                    Choose a strong password for <strong class="font-medium text-text">{@user.email}</strong>.
                  </p>
                </div>

                <.form
                  for={@form}
                  id="reset_password_form"
                  phx-submit="submit"
                  class="space-y-4"
                >
                  <.input
                    field={@form[:password]}
                    type="password"
                    label="New password"
                    autocomplete="new-password"
                    required
                    class="input-field h-14 px-4 text-base"
                  />
                  <.input
                    field={@form[:password_confirmation]}
                    type="password"
                    label="Confirm new password"
                    autocomplete="new-password"
                    required
                    class="input-field h-14 px-4 text-base"
                  />
                  <UIButton.button class="btn btn-primary h-13 w-full text-base">
                    Reset password
                  </UIButton.button>
                </.form>
              </div>
            </div>

            <footer class="text-xs text-text-muted">© {Date.utc_today().year} Contexla</footer>
          </section>

          <aside class="relative hidden min-h-dvh overflow-hidden bg-[#0f1330] lg:block">
            <div class="absolute -right-28 -top-36 size-[420px] rounded-full bg-[#885cf6]/30 blur-3xl">
            </div>
            <div class="absolute -bottom-40 -left-32 size-[440px] rounded-full bg-[#ff6a4d]/20 blur-3xl">
            </div>
          </aside>
        </div>
      </main>
    </Layouts.app>
    """
  end
end
