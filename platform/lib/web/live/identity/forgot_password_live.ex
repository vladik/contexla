defmodule Contexla.Platform.Web.Identity.ForgotPasswordLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Identity

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, form: to_form(%{"email" => ""}, as: "user"), submitted: false)}
  end

  @impl true
  def handle_event("submit", %{"user" => %{"email" => email}}, socket) do
    Identity.request_password_reset(email, fn token ->
      url(~p"/users/reset-password/#{token}")
    end)

    {:noreply, assign(socket, :submitted, true)}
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
                    Reset your password
                  </h1>
                  <p class="mt-4 max-w-sm text-[1.05rem] leading-7 text-text-muted">
                    Enter your email address and we'll send you a link to reset your password.
                  </p>
                </div>

                <div
                  :if={@submitted}
                  class="rounded-xl border border-emerald-300 bg-emerald-50 p-4 dark:border-emerald-700 dark:bg-emerald-950"
                >
                  <p class="text-sm font-medium text-emerald-800 dark:text-emerald-200">
                    If that email address is registered, you'll receive a reset link shortly.
                  </p>
                  <p class="mt-1 text-xs text-emerald-700 dark:text-emerald-300">
                    The link expires in 60 minutes. Check your spam folder if it doesn't arrive.
                  </p>
                </div>

                <.form
                  :if={!@submitted}
                  for={@form}
                  id="forgot_password_form"
                  phx-submit="submit"
                  class="space-y-4"
                >
                  <.input
                    field={@form[:email]}
                    type="email"
                    label="Email address"
                    autocomplete="email"
                    spellcheck="false"
                    required
                    class="input-field h-14 px-4 text-base"
                  />
                  <UIButton.button class="btn btn-primary h-13 w-full text-base">
                    Send reset link
                  </UIButton.button>
                </.form>

                <p class="mt-6 text-sm text-text-muted">
                  Remembered it?
                  <a href={~p"/users/log-in"} class="font-medium text-primary hover:underline">Back to log in</a>
                </p>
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
