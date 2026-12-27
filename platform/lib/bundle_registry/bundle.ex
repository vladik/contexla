defmodule Contexla.Platform.BundleRegistry.Bundle do
  @moduledoc """
  Validates and extracts `.contexla-app`, `.contexla-tool`, and `.contexla-connector` package bundles.

  Bundles are content-addressed — the same bundle always extracts to the same
  cache directory path (`sha256-<digest>/`), so re-installing is a no-op.
  """

  @app_manifest "application.json"
  @tool_manifest "tool.json"
  @connector_manifest "connector.json"

  @type bundle_type :: :application | :tool | :connector

  @type install_result :: %{
          type: bundle_type(),
          manifest: map(),
          digest: String.t(),
          install_dir: String.t(),
          ebin: String.t(),
          entry_module: String.t()
        }

  @spec install(Path.t(), Path.t()) :: {:ok, install_result()} | {:error, term()}
  def install(bundle_path, cache_dir) do
    with {:ok, bundle_bytes} <- File.read(bundle_path),
         digest <- sha256(bundle_bytes),
         install_dir <- Path.join(cache_dir, "sha256-#{digest}"),
         {:ok, files} <- unzip(bundle_bytes),
         {:ok, type, manifest_bytes} <- read_manifest(files),
         {:ok, manifest} <- Jason.decode(manifest_bytes),
         :ok <- verify_checksums(files),
         :ok <- maybe_extract(files, install_dir) do
      application = manifest["otpApplication"]
      version = manifest["version"]
      ebin = Path.join([install_dir, "lib", "#{application}-#{version}", "ebin"])
      entry_module = manifest["entryModule"]

      {:ok,
       %{
         type: type,
         manifest: manifest,
         digest: digest,
         install_dir: install_dir,
         ebin: ebin,
         entry_module: entry_module
       }}
    end
  end

  defp unzip(bytes) do
    case :zip.unzip(bytes, [:memory]) do
      {:ok, files} ->
        {:ok, Map.new(files, fn {name, data} -> {List.to_string(name), data} end)}

      {:error, reason} ->
        {:error, {:invalid_bundle, reason}}
    end
  end

  defp read_manifest(files) do
    cond do
      Map.has_key?(files, @app_manifest) -> {:ok, :application, files[@app_manifest]}
      Map.has_key?(files, @tool_manifest) -> {:ok, :tool, files[@tool_manifest]}
      Map.has_key?(files, @connector_manifest) -> {:ok, :connector, files[@connector_manifest]}
      true -> {:error, :missing_manifest}
    end
  end

  defp verify_checksums(files) do
    case Map.fetch(files, "CHECKSUMS") do
      {:ok, checksums_data} ->
        bad =
          checksums_data
          |> String.split("\n", trim: true)
          |> Enum.reject(fn line ->
            case String.split(line, "  ", parts: 2) do
              [expected, path] ->
                case Map.fetch(files, path) do
                  {:ok, data} -> sha256(data) == expected
                  :error -> false
                end

              _ ->
                false
            end
          end)

        if bad == [], do: :ok, else: {:error, {:checksum_mismatch, bad}}

      :error ->
        {:error, :missing_checksums}
    end
  end

  defp maybe_extract(files, dir) do
    if File.dir?(dir) do
      :ok
    else
      case extract_files(files, dir) do
        :ok ->
          :ok

        error ->
          File.rm_rf(dir)
          error
      end
    end
  end

  defp extract_files(files, dir) do
    with :ok <- File.mkdir_p(dir) do
      Enum.reduce_while(files, :ok, fn {name, data}, :ok ->
        if name == "CHECKSUMS" do
          {:cont, :ok}
        else
          path = Path.join(dir, name)

          case File.mkdir_p(Path.dirname(path)) do
            :ok ->
              case File.write(path, data) do
                :ok -> {:cont, :ok}
                {:error, reason} -> {:halt, {:error, {:write_failed, path, reason}}}
              end

            {:error, reason} ->
              {:halt, {:error, {:mkdir_failed, Path.dirname(path), reason}}}
          end
        end
      end)
    end
  end

  defp sha256(bytes),
    do: :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)
end
