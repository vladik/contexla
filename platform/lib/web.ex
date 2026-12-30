defmodule Contexla.Platform.Web do
  @moduledoc """
  The entrypoint for defining your web interface, such
  as controllers, components, channels, and so on.

  This can be used in your application as:

      use Contexla.Platform.Web, :controller
      use Contexla.Platform.Web, :html

  The definitions below will be executed for every controller,
  component, etc, so keep them short and clean, focused
  on imports, uses and aliases.

  Do NOT define functions inside the quoted expressions
  below. Instead, define additional modules and import
  those modules here.
  """

  def static_paths, do: ~w(assets fonts images favicon.ico robots.txt)

  def router do
    quote do
      use Phoenix.Router, helpers: false

      # Import common connection and controller functions to use in pipelines
      import Plug.Conn
      import Phoenix.Controller
      import Phoenix.LiveView.Router
    end
  end

  def channel do
    quote do
      use Phoenix.Channel
    end
  end

  def controller do
    quote do
      use Phoenix.Controller, formats: [:html, :json]

      use Gettext, backend: Contexla.Platform.Web.Gettext

      import Plug.Conn

      unquote(verified_routes())
    end
  end

  def live_view do
    quote do
      use Phoenix.LiveView

      def handle_event("clear-flash", %{"key" => key}, socket) do
        {:noreply, Phoenix.LiveView.clear_flash(socket, key)}
      end

      def handle_event("clear-flash", _params, socket) do
        {:noreply, Phoenix.LiveView.clear_flash(socket)}
      end

      def handle_event("show_bookmark_popup", _params, socket) do
        {:noreply, Phoenix.Component.assign(socket, :bookmark_popup_open, true)}
      end

      def handle_event("close_bookmark_popup", _params, socket) do
        {:noreply, Phoenix.Component.assign(socket, :bookmark_popup_open, false)}
      end

      def handle_event("add_bookmark", %{"url" => raw_url, "name" => name}, socket) do
        trimmed = String.trim(name)
        ctx = socket.assigns[:current_user_context]
        alias Contexla.Platform.Web.BookmarkPolicy

        with true <- trimmed != "",
             %{user: %{id: user_id}, role: role} <- ctx,
             {:ok, url} <- BookmarkPolicy.validate_and_normalize(raw_url),
             false <- BookmarkPolicy.admin_path?(URI.parse(url).path) and role != :admin do
          Contexla.Platform.Identity.add_bookmark(user_id, url, trimmed)
        end

        {:noreply,
         socket
         |> Contexla.Platform.Web.__reload_bookmarks__()
         |> Phoenix.Component.assign(:bookmark_popup_open, false)}
      end

      def handle_event("remove_bookmark", %{"id" => id}, socket) do
        ctx = socket.assigns[:current_user_context]
        if ctx && ctx.user, do: Contexla.Platform.Identity.remove_bookmark(ctx.user.id, id)
        {:noreply, Contexla.Platform.Web.__reload_bookmarks__(socket)}
      end

      def handle_event("rename_bookmark", %{"bookmark_id" => id, "name" => name}, socket) do
        ctx = socket.assigns[:current_user_context]

        if ctx && ctx.user do
          trimmed = String.trim(name)

          if trimmed != "",
            do: Contexla.Platform.Identity.rename_bookmark(ctx.user.id, id, trimmed)
        end

        {:noreply, Contexla.Platform.Web.__reload_bookmarks__(socket)}
      end

      def handle_event("move_bookmark_up", %{"id" => id}, socket) do
        ctx = socket.assigns[:current_user_context]
        if ctx && ctx.user, do: Contexla.Platform.Identity.move_bookmark_up(ctx.user.id, id)
        {:noreply, Contexla.Platform.Web.__reload_bookmarks__(socket)}
      end

      def handle_event("move_bookmark_down", %{"id" => id}, socket) do
        ctx = socket.assigns[:current_user_context]
        if ctx && ctx.user, do: Contexla.Platform.Identity.move_bookmark_down(ctx.user.id, id)
        {:noreply, Contexla.Platform.Web.__reload_bookmarks__(socket)}
      end

      unquote(html_helpers())
    end
  end

  def __reload_bookmarks__(socket) do
    alias Contexla.Platform.Web.BookmarkPolicy

    case socket.assigns[:current_user_context] do
      %{user: %{id: user_id}, role: role} ->
        bookmarks =
          user_id
          |> Contexla.Platform.Identity.list_bookmarks()
          |> Enum.filter(fn bm ->
            bm_path = bm.url |> URI.parse() |> Map.get(:path, bm.url)
            not (BookmarkPolicy.admin_path?(bm_path) and role != :admin)
          end)

        Phoenix.Component.assign(socket, :user_bookmarks, bookmarks)

      _ ->
        socket
    end
  end

  def live_component do
    quote do
      use Phoenix.LiveComponent

      unquote(html_helpers())
    end
  end

  def html do
    quote do
      use Phoenix.Component

      # Import convenience functions from controllers
      import Phoenix.Controller,
        only: [get_csrf_token: 0, view_module: 1, view_template: 1]

      # Include general helpers for rendering HTML
      unquote(html_helpers())
    end
  end

  defp html_helpers do
    quote do
      # Translation
      use Gettext, backend: Contexla.Platform.Web.Gettext

      # HTML escaping functionality
      import Phoenix.HTML
      # UI components
      import Contexla.UI.Kit.Icon
      import Contexla.UI.Kit.Input
      import Contexla.UI.Layout.Components
      import Contexla.UI.Layout.ApplicationFrame
      import Contexla.UI.Layout.Patterns
      import Contexla.UI.Kit.Badge
      import Contexla.UI.Kit.Header
      import Contexla.UI.Kit.IconPicker
      import Contexla.UI.Kit.Tabs

      # Common modules used in templates
      alias Phoenix.LiveView.JS
      alias Contexla.Platform.Web.Layouts
      alias Contexla.UI.Kit.Avatar, as: UIAvatar
      alias Contexla.UI.Kit.Button, as: UIButton
      alias Contexla.UI.Kit.Modal, as: UIModal

      # Routes generation with the ~p sigil
      unquote(verified_routes())
    end
  end

  def verified_routes do
    quote do
      use Phoenix.VerifiedRoutes,
        endpoint: Contexla.Platform.Web.Endpoint,
        router: Contexla.Platform.Web.Router,
        statics: Contexla.Platform.Web.static_paths()
    end
  end

  @doc """
  When used, dispatch to the appropriate controller/live_view/etc.
  """
  defmacro __using__(which) when is_atom(which) do
    apply(__MODULE__, which, [])
  end
end
