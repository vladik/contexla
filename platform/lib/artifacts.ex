defmodule Contexla.Platform.Artifacts do
  @moduledoc """
  Artifacts domain — platform-owned persistence for files.

  Platform-level artifacts (no application_instance_id) require admin access.
  Instance-scoped artifacts are accessible to any authenticated user (organization-wide for v1).

  Trusted internal paths (Tool workers, platform services) use create_trusted/6,
  which bypasses UserContext and records a system audit entry.
  """

  import Ecto.Query, only: [from: 2]

  alias Contexla.Platform.{Repo}
  alias Contexla.Platform.Identity.UserContext
  alias Contexla.Platform.Artifacts.Store

  @doc """
  Creates an Artifact for the given resource. Requires admin when instance_id is nil.
  attrs must include: filename (string), content_type (string), bytes (binary).
  Optional: instance_id (UUID string) — verified to exist before use.
  """
  def create(%UserContext{role: :admin} = ctx, resource_type, resource_id, attrs) do
    case Map.fetch(attrs, :instance_id) do
      {:ok, instance_id} when not is_nil(instance_id) ->
        with :ok <- verify_instance_exists(instance_id) do
          do_create(ctx, resource_type, resource_id, instance_id, attrs)
        end

      _ ->
        do_create(ctx, resource_type, resource_id, nil, attrs)
    end
  end

  def create(
        %UserContext{} = ctx,
        resource_type,
        resource_id,
        %{instance_id: instance_id} = attrs
      )
      when not is_nil(instance_id) do
    with :ok <- verify_instance_exists(instance_id) do
      do_create(ctx, resource_type, resource_id, instance_id, attrs)
    end
  end

  def create(%UserContext{}, _resource_type, _resource_id, _attrs),
    do: {:error, :unauthorized}

  @doc "Retrieves artifact metadata. Admin can access platform artifacts; others only instance-scoped."
  def get(%UserContext{role: :admin}, id), do: Store.get(id)

  def get(%UserContext{}, id) do
    case Store.get(id) do
      {:ok, artifact} when is_nil(artifact.application_instance_id) -> {:error, :unauthorized}
      result -> result
    end
  end

  @doc "Lists artifacts for a resource. Non-admin results are filtered to instance-scoped only."
  def list_for_resource(%UserContext{role: :admin}, resource_type, resource_id) do
    {:ok, Store.list_for_resource(resource_type, resource_id)}
  end

  def list_for_resource(%UserContext{}, resource_type, resource_id) do
    artifacts =
      resource_type
      |> Store.list_for_resource(resource_id)
      |> Enum.filter(&(not is_nil(&1.application_instance_id)))

    {:ok, artifacts}
  end

  @doc "Downloads artifact bytes. Verifies SHA-256 and size on retrieval."
  def download(%UserContext{role: :admin}, id), do: Store.download(id)

  def download(%UserContext{}, id) do
    case Store.get(id) do
      {:ok, artifact} when is_nil(artifact.application_instance_id) -> {:error, :unauthorized}
      {:ok, _} -> Store.download(id)
      error -> error
    end
  end

  @doc "Deletes an artifact. Admin only. Preserves DB record if S3 delete fails."
  def delete(%UserContext{role: :admin} = ctx, id), do: Store.delete(ctx, id)
  def delete(%UserContext{}, _id), do: {:error, :unauthorized}

  @doc """
  Trusted internal create — for platform workers that have already verified scope.
  Records a system audit entry. instance_id may be nil for platform-level resources.
  """
  def create_trusted(resource_type, resource_id, instance_id, filename, content_type, bytes) do
    Store.create_system(resource_type, resource_id, instance_id, filename, content_type, bytes)
  end

  @doc """
  Trusted internal delete — for compensating partial artifact uploads on failure.
  Best-effort: S3 deletion failure is tolerated (the orphaned object can be
  cleaned up by lifecycle rules). DB record is always removed when S3 succeeds.
  """
  def delete_trusted(id) do
    Store.delete_system(id)
  end

  # ── Private ──────────────────────────────────────────────────────────────────

  defp do_create(ctx, resource_type, resource_id, instance_id, attrs) do
    filename = Map.fetch!(attrs, :filename)
    content_type = Map.fetch!(attrs, :content_type)
    bytes = Map.fetch!(attrs, :bytes)
    Store.create(ctx, resource_type, resource_id, instance_id, filename, content_type, bytes)
  end

  defp verify_instance_exists(instance_id) do
    case Repo.one(
           from i in "application_instances",
             where: i.id == type(^instance_id, :binary_id),
             select: i.id
         ) do
      nil -> {:error, :instance_not_found}
      _ -> :ok
    end
  end
end
