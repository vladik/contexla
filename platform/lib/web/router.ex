defmodule Contexla.Platform.Web.Router do
  use Contexla.Platform.Web, :router

  import Contexla.Platform.Web.UserAuth

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {Contexla.Platform.Web.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_user_context
    plug :assign_root_shell
  end

  defp assign_root_shell(conn, _opts) do
    alias Contexla.Platform.Web.BookmarkPolicy

    public_path? =
      conn.request_path == "/users/log-in" or
        conn.request_path == "/users/forgot-password" or
        String.starts_with?(conn.request_path, "/users/reset-password/")

    mode = if public_path?, do: :public, else: :platform

    user_context = conn.assigns[:current_user_context]

    instances =
      case user_context do
        %Contexla.Platform.Identity.UserContext{user: %Contexla.Platform.Identity.User{}} = scope ->
          Contexla.Platform.Applications.list_navigation_instances(scope)

        _other ->
          []
      end

    {raw_bookmarks, role} =
      case user_context do
        %Contexla.Platform.Identity.UserContext{
          user: %Contexla.Platform.Identity.User{id: uid},
          role: role
        } ->
          {Contexla.Platform.Identity.list_bookmarks(uid), role}

        _other ->
          {[], nil}
      end

    bookmarks =
      Enum.filter(raw_bookmarks, fn bm ->
        bm_path = bm.url |> URI.parse() |> Map.get(:path, bm.url)
        not (BookmarkPolicy.admin_path?(bm_path) and role != :admin)
      end)

    raw_url =
      if conn.query_string != "" and conn.query_string != nil,
        do: conn.request_path <> "?" <> conn.query_string,
        else: conn.request_path

    current_url = BookmarkPolicy.filter_url(raw_url)

    conn
    |> Plug.Conn.assign(:root_shell, mode)
    |> Plug.Conn.assign(:current_path, conn.request_path)
    |> Plug.Conn.assign(:current_url, current_url)
    |> Plug.Conn.assign(:navigation_instances, instances)
    |> Plug.Conn.assign(:user_bookmarks, bookmarks)
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  pipeline :api_auth do
    plug Contexla.Platform.Web.Plugs.ApiAuth
  end

  scope "/oauth2", Contexla.Platform.Web do
    pipe_through :browser

    get "/callback", OAuthController, :callback
  end

  scope "/webhooks", Contexla.Platform.Web do
    pipe_through :api

    post "/:connection_id", WebhookController, :receive
  end

  scope "/health", Contexla.Platform.Web do
    pipe_through :api

    get "/live", HealthController, :live
    get "/ready", HealthController, :ready
  end

  scope "/api/mcp", Contexla.Platform.Web do
    pipe_through :api

    post "/", McpController, :handle
  end

  # GET handled outside :api pipeline so Accept: text/event-stream returns 405, not 406.
  scope "/api/mcp", Contexla.Platform.Web do
    get "/", McpController, :get
  end

  scope "/api", Contexla.Platform.Web.Api do
    pipe_through [:api, :api_auth]

    get "/runs/:id", RunController, :show
    get "/instances", InstanceController, :index
    get "/instances/:id/runs", InstanceController, :runs
  end

  # Enable LiveDashboard in development
  if Application.compile_env(:contexla, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: Contexla.Platform.Telemetry
    end
  end

  ## Authentication routes

  scope "/", Contexla.Platform.Web do
    pipe_through [:browser, :require_authenticated_user]

    live_session :require_authenticated_user,
      on_mount: [
        {Contexla.Platform.Web.UserAuth, :require_authenticated},
        {Contexla.Platform.Web.UserAuth, :assign_navigation}
      ] do
      live "/users/settings", Identity.SettingsLive, :edit
    end

    post "/users/update-password", UserSessionController, :update_password
  end

  scope "/", Contexla.Platform.Web do
    pipe_through [:browser, :require_authenticated_user, :require_password_change_completed]

    get "/applications/new/:application_id/:surface", ApplicationSurfaceController, :new

    post "/bookmarks", BookmarksController, :add
    post "/bookmarks/:id/remove", BookmarksController, :remove
    post "/bookmarks/:id/rename", BookmarksController, :rename
    post "/bookmarks/:id/move", BookmarksController, :move

    get "/api/agent/activity", AgentActivityController, :index

    get "/application-operations/:instance_id/:operation_id",
        ApplicationOperationController,
        :read

    post "/application-operations/:instance_id/:operation_id",
         ApplicationOperationController,
         :execute

    live_session :platform,
      on_mount: [
        {Contexla.Platform.Web.UserAuth, :require_authenticated},
        {Contexla.Platform.Web.UserAuth, :assign_navigation}
      ] do
      live "/", Platform.HomeLive, :index
      live "/applications", Applications.IndexLive, :index
      live "/applications/new", Applications.NewLive, :new
      live "/applications/:instance_id/settings", Applications.SettingsLive, :edit
      live "/agent", Intelligence.AgentLive, :index
      live "/agent/:session_id", Intelligence.AgentLive, :show
      live "/approvals", Intelligence.AgentLive, :legacy_approvals
      live "/activities", Platform.ActivitiesLive, :index
      live "/connections", Connections.ConnectionsLive, :index
      live "/connections/new", Connections.ConnectionsLive, :new
      live "/connections/:id/edit", Connections.ConnectionsLive, :edit
      live "/notifications", Notifications.NotificationsLive, :index
      live "/notifications/new", Notifications.NotificationsLive, :new
      live "/notifications/:id", Notifications.NotificationsLive, :show
      live "/views", Views.IndexLive, :index
      live "/views/new", Views.SettingsLive, :new
      live "/views/:id/edit", Views.SettingsLive, :edit
    end

    get "/views/:id/preview", ViewsController, :preview

    get "/applications/:instance_id", ApplicationSurfaceController, :show_default
    get "/applications/:instance_id/:surface", ApplicationSurfaceController, :show

    get "/artifacts/:id/download", ArtifactController, :download
  end

  scope "/", Contexla.Platform.Web do
    pipe_through [
      :browser,
      :require_authenticated_user,
      :require_password_change_completed,
      :require_admin
    ]

    live_session :installation_admin,
      on_mount: [
        {Contexla.Platform.Web.UserAuth, :require_admin},
        {Contexla.Platform.Web.UserAuth, :assign_navigation}
      ] do
      live "/operations", Platform.OperationsLive, :index
      live "/admin", Admin.IndexLive, :index
      live "/admin/jobs", Admin.JobsLive, :index
      live "/admin/users", Admin.UsersLive, :index
      live "/admin/users/new", Admin.UsersLive, :new
      live "/admin/users/:id/edit", Admin.UsersLive, :edit
      live "/browsing/browser-profiles", Browsing.BrowserProfilesLive, :index
      live "/browsing/browser-profiles/new", Browsing.BrowserProfilesLive, :new
      live "/browsing/browser-profiles/:id/edit", Browsing.BrowserProfilesLive, :edit
      live "/browsing/identities", Browsing.IdentitiesLive, :index
      live "/browsing/identities/new", Browsing.IdentitiesLive, :new
      live "/browsing/identities/:id/edit", Browsing.IdentitiesLive, :edit
      live "/browsing/session-profiles", Browsing.SessionProfilesLive, :index
      live "/browsing/session-profiles/new", Browsing.SessionProfilesLive, :new
      live "/browsing/session-profiles/:id/edit", Browsing.SessionProfilesLive, :edit
      live "/browsing/routing-profiles", Browsing.RoutingProfilesLive, :index
      live "/browsing/routing-profiles/new", Browsing.RoutingProfilesLive, :new
      live "/browsing/routing-profiles/:id/edit", Browsing.RoutingProfilesLive, :edit
      live "/browsing/scenarios", Browsing.ScenariosLive, :index
      live "/browsing/scenarios/new", Browsing.ScenariosLive, :new
      live "/browsing/scenarios/:id/edit", Browsing.ScenariosLive, :edit
      live "/secrets", Secrets.SecretsLive, :index
      live "/secrets/new", Secrets.SecretsLive, :new
      live "/secrets/:id/edit", Secrets.SecretsLive, :edit
      live "/settings", Platform.SettingsLive, :index
    end

    get "/operations/support-bundle", SupportBundleController, :download
  end

  scope "/v", Contexla.Platform.Web do
    pipe_through [:browser]

    get "/:slug", ViewsController, :show
  end

  scope "/", Contexla.Platform.Web do
    pipe_through [:browser]

    live_session :current_user,
      on_mount: [{Contexla.Platform.Web.UserAuth, :mount_current_user_context}] do
      live "/users/log-in", Identity.LoginLive, :new
      live "/users/forgot-password", Identity.ForgotPasswordLive, :new
      live "/users/reset-password/:token", Identity.ResetPasswordLive, :edit
    end

    post "/users/log-in", UserSessionController, :create
    delete "/users/log-out", UserSessionController, :delete
  end
end
