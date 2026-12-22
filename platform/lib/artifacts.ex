defmodule Contexla.Platform.Artifacts do
  @moduledoc "Platform services for immutable, evidence-bearing files."

  alias Contexla.Platform.Identity.UserContext
  alias Contexla.Platform.Applications.Instance
  alias Contexla.Platform.Identity.User
  alias Contexla.Platform.Artifacts.{Artifact, Catalog, Storage}

  def fetch(%UserContext{user: %User{}}, id), do: Catalog.get_by_id(id)

  def list_for_instance(%UserContext{user: %User{}}, instance_id) do
    Catalog.list_for_instance(instance_id)
  end

  def store_validated_source(
        %UserContext{user: %User{} = user},
        %Instance{} = instance,
        source_path,
        validation,
        attrs
      ) do
    kind = Map.fetch!(attrs, :kind)

    case Catalog.get_dedup(instance.id, kind, validation.sha256) do
      %Artifact{} = artifact ->
        {:ok, artifact}

      nil ->
        with {:ok, storage_key} <-
               Storage.persist(source_path, validation.sha256, validation.byte_size) do
          artifact_attrs = %{
            kind: kind,
            source_type: validation.source_type,
            filename: safe_filename(Map.fetch!(attrs, :filename)),
            media_type: Map.get(attrs, :media_type, "application/zip"),
            sha256: validation.sha256,
            byte_size: validation.byte_size,
            storage_key: storage_key,
            metadata: Map.fetch!(attrs, :metadata)
          }

          %Artifact{}
          |> Artifact.create_changeset(artifact_attrs, instance, user)
          |> Catalog.insert()
        end
    end
  end

  @doc "Returns the managed local path for an Artifact."
  def local_path(%Artifact{storage_key: storage_key}), do: Storage.path_for_key(storage_key)

  def store_tool_input(
        %UserContext{user: %User{} = user},
        %Instance{} = instance,
        input
      )
      when is_map(input) do
    encoded = Jason.encode!(input)
    sha256 = :crypto.hash(:sha256, encoded) |> Base.encode16(case: :lower)
    byte_size = byte_size(encoded)

    case Catalog.get_dedup(instance.id, "tool_input", sha256) do
      %Artifact{} = artifact ->
        {:ok, artifact}

      nil ->
        temporary =
          Path.join(
            System.tmp_dir!(),
            "contexla-tool-input-#{System.unique_integer([:positive])}.json"
          )

        try do
          with :ok <- File.write(temporary, encoded, [:binary, :exclusive]),
               {:ok, storage_key} <- Storage.persist(temporary, sha256, byte_size) do
            attrs = %{
              kind: "tool_input",
              source_type: "tool_runtime",
              filename: "tool-input-#{sha256}.json",
              media_type: "application/json",
              sha256: sha256,
              byte_size: byte_size,
              storage_key: storage_key,
              metadata: %{"internal" => true}
            }

            %Artifact{}
            |> Artifact.create_changeset(attrs, instance, user)
            |> Catalog.insert()
          end
        after
          File.rm(temporary)
        end
    end
  end

  defp safe_filename(filename) do
    filename
    |> to_string()
    |> Path.basename()
    |> String.slice(0, 255)
  end
end
