defmodule Contexla.Applications.DigitalEstateAssessment.SourceNormalizer do
  @moduledoc "Normalizes a Drupal snapshot ZIP into the DEA internal format."

  def normalize(zip_path) do
    with {:ok, entries} <- read_zip(zip_path) do
      documents = extract_documents(entries)
      evidence = extract_evidence(entries)
      resources = extract_resources(documents)

      {:ok,
       %{
         documents: documents,
         evidence: evidence,
         resources: resources,
         relationships: [],
         target_key: target_key(zip_path),
         collected_at: DateTime.utc_now(:second),
         limitations: []
       }}
    end
  end

  defp read_zip(path) do
    case :zip.unzip(to_charlist(path), [:memory]) do
      {:ok, files} -> {:ok, files}
      {:error, reason} -> {:error, {:zip_read_failed, reason}}
    end
  end

  defp extract_documents(entries) do
    entries
    |> Enum.filter(fn {name, _} -> Path.extname(to_string(name)) == ".json" end)
    |> Enum.reduce(%{}, fn {name, data}, acc ->
      path = to_string(name)
      case Jason.decode(data) do
        {:ok, parsed} -> Map.put(acc, path, parsed)
        {:error, _} -> acc
      end
    end)
  end

  defp extract_evidence(entries) do
    Enum.map(entries, fn {name, data} ->
      path = to_string(name)
      %{
        path: path,
        kind: "file",
        media_type: media_type(path),
        sha256: :crypto.hash(:sha256, data) |> Base.encode16(case: :lower),
        byte_size: byte_size(data),
        metadata: %{}
      }
    end)
  end

  defp extract_resources(documents) do
    extract_cms(documents) ++ extract_modules(documents) ++ extract_themes(documents)
  end

  defp extract_cms(documents) do
    case find_document(documents, "drupal-status.json") do
      nil ->
        []

      status ->
        [
          %{
            kind: "cms",
            external_key: "drupal",
            name: "Drupal",
            attributes: status,
            evidence_path: find_path(documents, "drupal-status.json")
          }
        ]
    end
  end

  defp extract_modules(documents) do
    path = find_path(documents, "modules.json")

    case find_document(documents, "modules.json") do
      nil -> []
      mods when is_map(mods) -> Enum.map(mods, &map_module_entry(&1, path))
      mods when is_list(mods) -> Enum.map(mods, &list_module_entry(&1, path))
    end
  end

  defp extract_themes(documents) do
    path = find_path(documents, "themes.json")

    case find_document(documents, "themes.json") do
      nil -> []
      themes when is_map(themes) -> Enum.map(themes, &map_theme_entry(&1, path))
      themes when is_list(themes) -> Enum.map(themes, &list_theme_entry(&1, path))
    end
  end

  defp map_module_entry({key, item}, path) do
    %{
      kind: "module",
      external_key: key,
      name: item["name"] || (item["info"] && item["info"]["name"]) || key,
      attributes: item,
      evidence_path: path
    }
  end

  defp list_module_entry(item, path) do
    key = item["machine_name"] || item["name"] || "unknown"
    %{kind: "module", external_key: key, name: item["name"] || key, attributes: item, evidence_path: path}
  end

  defp map_theme_entry({key, item}, path) do
    %{
      kind: "theme",
      external_key: key,
      name: item["name"] || (item["info"] && item["info"]["name"]) || key,
      attributes: item,
      evidence_path: path
    }
  end

  defp list_theme_entry(item, path) do
    key = item["machine_name"] || item["name"] || "unknown"
    %{kind: "theme", external_key: key, name: item["name"] || key, attributes: item, evidence_path: path}
  end

  defp find_document(documents, basename) do
    case find_path(documents, basename) do
      nil -> nil
      path -> documents[path]
    end
  end

  defp find_path(documents, basename),
    do: Enum.find_value(documents, fn {path, _} -> if Path.basename(path) == basename, do: path end)

  defp target_key(zip_path), do: zip_path |> Path.basename() |> Path.rootname()

  defp media_type(path) do
    case Path.extname(path) do
      ".json" -> "application/json"
      ".xml" -> "application/xml"
      ".txt" -> "text/plain"
      _ -> "application/octet-stream"
    end
  end
end
