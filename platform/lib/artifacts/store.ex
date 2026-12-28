defmodule Contexla.Platform.Artifacts.Store do
  import Ecto.Query

  alias Contexla.Platform.{Repo, AuditLog}
  alias Contexla.Platform.Identity.{UserContext, User}
  alias Contexla.Platform.Artifacts.{Artifact, Storage}

  def create(
        %UserContext{user: %User{}} = ctx,
        resource_type,
        resource_id,
        instance_id,
        filename,
        content_type,
        bytes
      )
      when is_binary(bytes) do
    do_create(resource_type, resource_id, instance_id, filename, content_type, bytes, fn id,
                                                                                         size_bytes ->
      {:ok, _} =
        AuditLog.record(ctx, %{
          action: "artifact.created",
          resource_type: resource_type,
          resource_id: resource_id,
          metadata: %{artifact_id: id, filename: filename, size_bytes: size_bytes}
        })
    end)
  end

  def create_system(resource_type, resource_id, instance_id, filename, content_type, bytes)
      when is_binary(bytes) do
    do_create(resource_type, resource_id, instance_id, filename, content_type, bytes, fn id,
                                                                                         size_bytes ->
      {:ok, _} =
        AuditLog.record_system(%{
          action: "artifact.created",
          resource_type: resource_type,
          resource_id: resource_id,
          metadata: %{artifact_id: id, filename: filename, size_bytes: size_bytes}
        })
    end)
  end

  def get(id) do
    case Repo.get(Artifact, id) do
      nil -> {:error, :not_found}
      artifact -> {:ok, artifact}
    end
  end

  def list_for_resource(resource_type, resource_id) do
    Repo.all(
      from a in Artifact,
        where: a.resource_type == ^resource_type and a.resource_id == ^resource_id,
        order_by: [desc: a.inserted_at]
    )
  end

  def download(id) do
    with {:ok, artifact} <- get(id),
         {:ok, bytes} <- Storage.get_object(artifact.object_key, artifact.size_bytes) do
      actual_size = byte_size(bytes)
      actual_sha256 = :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)

      cond do
        actual_size != artifact.size_bytes -> {:error, :integrity_mismatch}
        actual_sha256 != artifact.sha256 -> {:error, :integrity_mismatch}
        true -> {:ok, bytes, artifact}
      end
    end
  end

  def delete_system(id) do
    with {:ok, artifact} <- get(id) do
      case Storage.delete_object(artifact.object_key) do
        :ok ->
          case Repo.delete(artifact) do
            {:ok, _} -> :ok
            {:error, reason} -> {:error, reason}
          end

        {:error, reason} ->
          {:error, {:s3_delete_failed, reason}}
      end
    end
  end

  def delete(%UserContext{user: %User{}} = ctx, id) do
    with {:ok, artifact} <- get(id) do
      case Storage.delete_object(artifact.object_key) do
        :ok ->
          result =
            Repo.transaction(fn ->
              Repo.delete!(artifact)

              {:ok, _} =
                AuditLog.record(ctx, %{
                  action: "artifact.deleted",
                  resource_type: artifact.resource_type,
                  resource_id: artifact.resource_id,
                  metadata: %{artifact_id: id}
                })

              :ok
            end)

          case result do
            {:ok, :ok} -> :ok
            {:error, reason} -> {:error, reason}
          end

        {:error, reason} ->
          {:error, {:storage_delete_failed, reason}}
      end
    end
  end

  # ── Private ──────────────────────────────────────────────────────────────────

  defp do_create(resource_type, resource_id, instance_id, filename, content_type, bytes, audit_fn) do
    size_bytes = byte_size(bytes)

    max_bytes =
      Application.get_env(:contexla, :artifacts, [])[:max_file_size_bytes] || 32 * 1024 * 1024

    if size_bytes > max_bytes do
      {:error, {:file_too_large, size_bytes, max_bytes}}
    else
      id = Ecto.UUID.generate()
      object_key = "artifacts/#{id}"
      sha256 = :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)

      with :ok <- Storage.put_object(object_key, bytes, content_type) do
        result =
          try do
            Repo.transaction(fn ->
              attrs = %{
                id: id,
                resource_type: resource_type,
                resource_id: resource_id,
                application_instance_id: instance_id,
                object_key: object_key,
                filename: filename,
                content_type: content_type,
                size_bytes: size_bytes,
                sha256: sha256
              }

              case Artifact.insert_changeset(attrs) |> Repo.insert() do
                {:ok, artifact} ->
                  audit_fn.(artifact.id, size_bytes)
                  artifact

                {:error, changeset} ->
                  Repo.rollback(changeset)
              end
            end)
          rescue
            e -> {:error, {:registration_exception, e}}
          end

        case result do
          {:ok, artifact} ->
            {:ok, artifact}

          {:error, _} = err ->
            # Upload succeeded but registration failed — remove the orphaned object.
            _ = Storage.delete_object(object_key)
            err
        end
      end
    end
  end
end
