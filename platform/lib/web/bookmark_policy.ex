defmodule Contexla.Platform.Web.BookmarkPolicy do
  @moduledoc false

  @platform_prefixes ~w[/agent /approvals /activities /applications /connections /notifications /views]
  @admin_prefixes ~w[/operations /admin /browsing /secrets /settings]

  # Per-surface query param specs: {path_pattern, %{param => validator}}
  # :uuid = must be a UUID format; {:enum, values} = must be one of the values
  @surface_params [
    {~r|^/applications/[^/]+/monitor$|,
     %{
       "monitor_id" => :uuid,
       "tab" => {:enum, ~w[overview pages checks schedule issues settings]}
     }},
    {~r|^/applications/[^/]+/runs$|, %{"run_id" => :uuid}},
    {~r|^/applications/[^/]+/monitor_runs$|, %{"monitor_id" => :uuid, "run_id" => :uuid}}
  ]

  @uuid_re ~r/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

  # True when the platform shell should render the star button on this path.
  def bookmarkable?(path) when is_binary(path) do
    path == "/" or management_path?(path)
  end

  def bookmarkable?(_), do: false

  # True for paths that require admin role.
  def admin_path?(path) when is_binary(path) do
    Enum.any?(@admin_prefixes, &(path == &1 or String.starts_with?(path, &1 <> "/")))
  end

  def admin_path?(_), do: false

  # Validates a raw URL for server-side storage. Rejects external/absolute URLs,
  # path traversal, non-bookmarkable paths, and invalid surface-specific params.
  # Accepts both management paths (bookmarkable?/1) and audience paths (/v/:slug).
  def validate_and_normalize(raw) when is_binary(raw) do
    case URI.parse(raw) do
      %URI{scheme: s} when s != nil ->
        {:error, :external_url}

      %URI{host: h} when h != nil ->
        {:error, :external_url}

      %URI{path: path, query: query} when is_binary(path) ->
        cond do
          not String.starts_with?(path, "/") ->
            {:error, :invalid_path}

          String.contains?(path, "..") ->
            {:error, :path_traversal}

          not storable_path?(path) ->
            {:error, :not_bookmarkable}

          true ->
            case validate_params(path, query) do
              {:ok, nil} -> {:ok, path}
              {:ok, qs} -> {:ok, "#{path}?#{qs}"}
              error -> error
            end
        end

      _ ->
        {:error, :invalid_url}
    end
  end

  def validate_and_normalize(_), do: {:error, :invalid_url}

  # Builds a path string from a URL, keeping only allowed query parameters.
  # Used for current_url tracking — strips unknown params without rejecting.
  def filter_url(url) when is_binary(url) do
    case URI.parse(url) do
      %URI{path: path, query: query} when is_binary(path) ->
        filtered = filter_query_for_path(path, query)
        if filtered, do: "#{path}?#{filtered}", else: path

      _ ->
        "/"
    end
  end

  def filter_url(_), do: "/"

  # True when the path is acceptable for bookmark storage (management OR audience page).
  defp storable_path?(path), do: bookmarkable?(path) or audience_path?(path)

  # Published view audience pages bookmarked from the management screen.
  defp audience_path?(path), do: Regex.match?(~r|^/v/[a-z0-9][a-z0-9-]*$|i, path)

  defp management_path?(path) do
    prefix_match?(path) and not form_path?(path) and not action_path?(path) and
      application_id_valid?(path)
  end

  defp prefix_match?(path) do
    Enum.any?(@platform_prefixes ++ @admin_prefixes, fn p ->
      path == p or String.starts_with?(path, p <> "/")
    end)
  end

  # Only creation forms (/new suffix), new-instance setup surfaces, and previews excluded.
  # Edit and settings paths are intentionally included — they are management screens.
  defp form_path?(path) do
    String.ends_with?(path, "/new") or
      String.starts_with?(path, "/applications/new/") or
      Regex.match?(~r|/preview$|, path)
  end

  # Specific controller-only action/download endpoints under known prefixes.
  defp action_path?(path) do
    path == "/operations/support-bundle"
  end

  # For /applications/:id/... paths, validate that the instance ID looks like a UUID.
  defp application_id_valid?(path) do
    if String.starts_with?(path, "/applications/") do
      case String.split(path, "/", parts: 4) do
        ["", "applications", id | _] -> uuid_format?(id)
        _ -> false
      end
    else
      true
    end
  end

  defp validate_params(_path, nil), do: {:ok, nil}

  defp validate_params(path, query) do
    params = URI.decode_query(query)

    case params_spec_for(path) do
      nil ->
        {:ok, nil}

      spec ->
        Enum.reduce_while(spec, %{}, fn {param, validator}, acc ->
          case Map.get(params, param) do
            nil ->
              {:cont, acc}

            value ->
              if valid_param?(value, validator),
                do: {:cont, Map.put(acc, param, value)},
                else: {:halt, {:error, {:invalid_param, param}}}
          end
        end)
        |> case do
          {:error, _} = e -> e
          kept when map_size(kept) == 0 -> {:ok, nil}
          kept -> {:ok, URI.encode_query(kept)}
        end
    end
  end

  defp filter_query_for_path(_path, nil), do: nil

  defp filter_query_for_path(path, query) do
    params = URI.decode_query(query)

    result =
      case params_spec_for(path) do
        nil ->
          %{}

        spec ->
          Enum.reduce(spec, %{}, fn {param, validator}, acc ->
            case Map.get(params, param) do
              nil ->
                acc

              value ->
                if valid_param?(value, validator), do: Map.put(acc, param, value), else: acc
            end
          end)
      end

    if map_size(result) == 0, do: nil, else: URI.encode_query(result)
  end

  defp params_spec_for(path) do
    Enum.find_value(@surface_params, fn {pattern, spec} ->
      if Regex.match?(pattern, path), do: spec
    end)
  end

  defp valid_param?(value, :uuid), do: uuid_format?(value)
  defp valid_param?(value, {:enum, allowed}), do: value in allowed

  defp uuid_format?(s), do: byte_size(s) == 36 and Regex.match?(@uuid_re, s)
end
