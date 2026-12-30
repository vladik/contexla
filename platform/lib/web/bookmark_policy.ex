defmodule Contexla.Platform.Web.BookmarkPolicy do
  @moduledoc false

  @platform_prefixes ~w[/agent /approvals /activities /applications /connections /notifications /views]
  @admin_prefixes ~w[/operations /admin /browsing /secrets /settings]
  @allowed_params ~w[monitor_id run_id tab]

  # Stable navigation destinations: known management-section paths, excluding
  # creation forms (/new suffix), new-instance setup surfaces, and previews.
  # Edit/settings paths are intentionally included — they are management screens,
  # not transient creation forms.
  def bookmarkable?(path) when is_binary(path) do
    path == "/" or management_path?(path)
  end

  def bookmarkable?(_), do: false

  # Returns true for paths that require admin role.
  def admin_path?(path) when is_binary(path) do
    Enum.any?(@admin_prefixes, &(path == &1 or String.starts_with?(path, &1 <> "/")))
  end

  def admin_path?(_), do: false

  # Validates a raw URL for server-side storage. Rejects external/absolute URLs,
  # path traversal, and non-bookmarkable paths. Strips disallowed query params.
  def validate_and_normalize(raw) when is_binary(raw) do
    case URI.parse(raw) do
      %URI{scheme: s} when s != nil -> {:error, :external_url}
      %URI{host: h} when h != nil -> {:error, :external_url}
      %URI{path: path, query: query} when is_binary(path) ->
        cond do
          not String.starts_with?(path, "/") -> {:error, :invalid_path}
          String.contains?(path, "..") -> {:error, :path_traversal}
          not bookmarkable?(path) -> {:error, :not_bookmarkable}
          true ->
            filtered = filter_query(query)
            {:ok, if(filtered, do: "#{path}?#{filtered}", else: path)}
        end

      _ ->
        {:error, :invalid_url}
    end
  end

  def validate_and_normalize(_), do: {:error, :invalid_url}

  # Builds a path string from a URL, keeping only allowed query parameters.
  def filter_url(url) when is_binary(url) do
    case URI.parse(url) do
      %URI{path: path, query: query} when is_binary(path) ->
        filtered = filter_query(query)
        if filtered, do: "#{path}?#{filtered}", else: path

      _ ->
        "/"
    end
  end

  def filter_url(_), do: "/"

  defp filter_query(nil), do: nil

  defp filter_query(query) do
    result = query |> URI.decode_query() |> Map.take(@allowed_params) |> URI.encode_query()
    if result == "", do: nil, else: result
  end

  defp management_path?(path) do
    Enum.any?(@platform_prefixes ++ @admin_prefixes, fn p ->
      path == p or String.starts_with?(path, p <> "/")
    end) and not form_path?(path)
  end

  # Only creation forms (/new suffix) and previews are non-bookmarkable.
  # Edit and settings paths are management screens, intentionally included.
  defp form_path?(path) do
    String.ends_with?(path, "/new") or
      String.starts_with?(path, "/applications/new/") or
      Regex.match?(~r|/preview$|, path)
  end
end
