defmodule Contexla.Platform.Web.BookmarksController do
  use Contexla.Platform.Web, :controller

  alias Contexla.Platform.Identity
  alias Contexla.Platform.Web.BookmarkPolicy

  def add(conn, %{"url" => raw_url, "name" => name}) do
    trimmed = String.trim(name || "")
    ctx = conn.assigns.current_user_context

    with true <- trimmed != "",
         %{user: %{id: user_id}, role: role} <- ctx,
         {:ok, url} <- BookmarkPolicy.validate_and_normalize(raw_url),
         false <- BookmarkPolicy.admin_path?(URI.parse(url).path) and role != :admin do
      Identity.add_bookmark(user_id, url, trimmed)
    end

    redirect(conn, to: back_path(conn))
  end

  def remove(conn, %{"id" => id}) do
    ctx = conn.assigns.current_user_context
    if match?(%{user: %{id: _}}, ctx), do: Identity.remove_bookmark(ctx.user.id, id)
    redirect(conn, to: back_path(conn))
  end

  def rename(conn, %{"id" => id, "name" => name}) do
    ctx = conn.assigns.current_user_context
    trimmed = String.trim(name || "")

    if match?(%{user: %{id: _}}, ctx) and trimmed != "",
      do: Identity.rename_bookmark(ctx.user.id, id, trimmed)

    redirect(conn, to: back_path(conn))
  end

  def move(conn, %{"id" => id, "direction" => direction}) do
    ctx = conn.assigns.current_user_context

    if match?(%{user: %{id: _}}, ctx) do
      case direction do
        "up" -> Identity.move_bookmark_up(ctx.user.id, id)
        "down" -> Identity.move_bookmark_down(ctx.user.id, id)
        _ -> nil
      end
    end

    redirect(conn, to: back_path(conn))
  end

  defp back_path(conn) do
    case Plug.Conn.get_req_header(conn, "referer") do
      [referer | _] -> referer |> URI.parse() |> Map.get(:path, "/") || "/"
      [] -> "/"
    end
  end
end
