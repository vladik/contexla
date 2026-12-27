defmodule Contexla.Platform.Web.Admin.IndexLive do
  use Contexla.Platform.Web, :live_view

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Administration")
     |> assign(:breadcrumbs, [%{label: "Administration", href: nil}])}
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
      <.surface>
        <:header>
          <.header id="admin-header" icon="hero-shield-check">
            Administration
            <:subtitle>Platform administration tools</:subtitle>
          </.header>
        </:header>

        <div class="grid grid-cols-1 gap-4 sm:grid-cols-2">
          <a href="/admin/users" class="group block">
            <.panel
              title="Users"
              description="Manage platform user accounts, roles, and passwords"
              icon="hero-users"
            >
              <span class="text-sm text-text-muted group-hover:text-text transition-colors">
                Manage users &rarr;
              </span>
            </.panel>
          </a>

          <a href="/admin/jobs" class="group block">
            <.panel
              title="Job Queue"
              description="Inspect and recover failed background jobs"
              icon="hero-queue-list"
            >
              <span class="text-sm text-text-muted group-hover:text-text transition-colors">
                Manage jobs &rarr;
              </span>
            </.panel>
          </a>
        </div>
      </.surface>
    </Layouts.app>
    """
  end
end
