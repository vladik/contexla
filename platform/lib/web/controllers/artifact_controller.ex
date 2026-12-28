defmodule Contexla.Platform.Web.ArtifactController do
  use Contexla.Platform.Web, :controller

  alias Contexla.Platform.Artifacts

  @inline_content_types ~w(image/png image/jpeg image/gif image/webp)

  def download(conn, %{"id" => id}) do
    ctx = conn.assigns.current_user_context

    case Artifacts.download(ctx, id) do
      {:ok, bytes, artifact} ->
        safe_filename = sanitize_filename(artifact.filename)

        disposition =
          if artifact.content_type in @inline_content_types, do: :inline, else: :attachment

        conn
        |> put_resp_header("x-content-type-options", "nosniff")
        |> send_download({:binary, bytes},
          filename: safe_filename,
          content_type: artifact.content_type,
          disposition: disposition
        )

      {:error, :not_found} ->
        conn |> put_status(:not_found) |> json(%{error: %{code: "not_found"}})

      {:error, :unauthorized} ->
        conn |> put_status(:forbidden) |> json(%{error: %{code: "forbidden"}})

      {:error, :not_configured} ->
        conn |> put_status(:service_unavailable) |> json(%{error: %{code: "storage_unavailable"}})

      {:error, _} ->
        conn |> put_status(:internal_server_error) |> json(%{error: %{code: "storage_error"}})
    end
  end

  defp sanitize_filename(filename) do
    result =
      filename
      |> Path.basename()
      |> String.replace(~r/[^\w.\-]/, "_")

    if result == "", do: "artifact", else: result
  end
end
