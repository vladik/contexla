defmodule Contexla.Tools.Sdk.PackageBuilder do
  @moduledoc "Builds deterministic trusted Tool package archives."

  @manifest "tool.json"
  @manifest_version 1

  alias Contexla.Tools.Sdk.Validator

  def build(manifest_path, app_path, output_path) do
    with {:ok, manifest_bytes} <- File.read(manifest_path),
         {:ok, manifest} <- Jason.decode(manifest_bytes),
         :ok <- validate_manifest(manifest),
         {:ok, definition} <- compiled_definition(manifest),
         :ok <- validate_entry_module(manifest, definition),
         {:ok, app_files} <- collect_app_files(app_path, manifest),
         files <- [{@manifest, manifest_bytes} | app_files] |> Enum.sort_by(&elem(&1, 0)),
         checksums <- checksums(files),
         archive <- zip(files ++ [{"CHECKSUMS", checksums}]),
         :ok <- File.mkdir_p(Path.dirname(output_path)),
         :ok <- File.write(output_path, archive) do
      {:ok,
       %{
         path: Path.expand(output_path),
         digest: sha256(archive),
         files: length(files) + 1,
         manifest: manifest
       }}
    end
  end

  defp validate_manifest(%{
         "manifestVersion" => @manifest_version,
         "toolId" => tool_id,
         "version" => version,
         "otpApplication" => otp_application,
         "entryModule" => entry_module,
         "sdkRequirement" => sdk_requirement,
         "queue" => queue
       })
       when is_binary(tool_id) and is_binary(version) and is_binary(otp_application) and
              is_binary(entry_module) and is_binary(sdk_requirement) and is_map(queue) do
    with true <- String.trim(tool_id) != "",
         true <- String.trim(version) != "",
         true <- Version.match?(sdk_version(), sdk_requirement),
         true <- valid_queue?(queue) do
      :ok
    else
      _ -> {:error, :invalid_manifest}
    end
  rescue
    Version.InvalidRequirementError -> {:error, :invalid_manifest}
  end

  defp validate_manifest(%{"manifestVersion" => v}) when v != @manifest_version,
    do: {:error, {:unsupported_manifest_version, v}}

  defp validate_manifest(_), do: {:error, :invalid_manifest}

  defp valid_queue?(%{"name" => name, "concurrency" => concurrency})
       when is_binary(name) and name != "" and is_integer(concurrency) and concurrency > 0,
       do: true

  defp valid_queue?(_), do: false

  defp compiled_definition(manifest) do
    manifest["entryModule"]
    |> then(&Module.concat([&1]))
    |> Validator.validate_module()
  end

  defp validate_entry_module(manifest, definition) do
    declared = manifest["entryModule"]
    compiled = definition.entry_module |> Module.split() |> Enum.join(".")

    if declared == compiled,
      do: :ok,
      else: {:error, {:manifest_definition_mismatch, :entry_module, declared, compiled}}
  end

  defp collect_app_files(app_path, manifest) do
    application = manifest["otpApplication"]
    version = manifest["version"]
    prefix = "lib/#{application}-#{version}"

    files =
      [Path.join(app_path, "ebin"), Path.join(app_path, "priv")]
      |> Enum.flat_map(&regular_files/1)
      |> Enum.sort()

    if files == [] do
      {:error, :compiled_application_not_found}
    else
      {:ok,
       Enum.map(files, fn source ->
         relative = source |> Path.relative_to(app_path) |> String.replace("\\", "/")
         {"#{prefix}/#{relative}", File.read!(source)}
       end)}
    end
  end

  defp regular_files(root) do
    case File.ls(root) do
      {:ok, names} ->
        Enum.flat_map(names, fn name ->
          path = Path.join(root, name)
          if File.dir?(path), do: regular_files(path), else: [path]
        end)

      {:error, :enoent} ->
        []
    end
  end

  defp checksums(files),
    do: Enum.map_join(files, "", fn {path, bytes} -> "#{sha256(bytes)}  #{path}\n" end)

  defp sha256(bytes),
    do: :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)

  defp sdk_version do
    :contexla_tool_sdk
    |> Application.spec(:vsn)
    |> to_string()
  end

  defp zip(files) do
    {locals, central, offset} =
      Enum.reduce(files, {[], [], 0}, fn {name, data}, {locals, central, offset} ->
        name = :unicode.characters_to_binary(name)
        crc = :erlang.crc32(data)
        size = byte_size(data)

        local =
          <<0x04034B50::little-32, 20::little-16, 0x0800::little-16, 0::little-16, 0::little-16,
            0x21::little-16, crc::little-32, size::little-32, size::little-32,
            byte_size(name)::little-16, 0::little-16, name::binary, data::binary>>

        directory =
          <<0x02014B50::little-32, 20::little-16, 20::little-16, 0x0800::little-16, 0::little-16,
            0::little-16, 0x21::little-16, crc::little-32, size::little-32, size::little-32,
            byte_size(name)::little-16, 0::little-16, 0::little-16, 0::little-16, 0::little-16,
            0::little-32, offset::little-32, name::binary>>

        {[local | locals], [directory | central], offset + byte_size(local)}
      end)

    central = central |> Enum.reverse() |> IO.iodata_to_binary()
    count = length(files)

    end_record =
      <<0x06054B50::little-32, 0::little-16, 0::little-16, count::little-16, count::little-16,
        byte_size(central)::little-32, offset::little-32, 0::little-16>>

    IO.iodata_to_binary([Enum.reverse(locals), central, end_record])
  end
end
