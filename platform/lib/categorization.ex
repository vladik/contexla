defmodule Contexla.Platform.Categorization do
  @moduledoc "Central tag catalog and resource-tag assignments."

  import Ecto.Query, warn: false

  alias Contexla.Platform.{Repo, AuditLog}
  alias Contexla.Platform.Identity.{User, UserContext}
  alias Contexla.Platform.Applications
  alias Contexla.Platform.Applications.Instance
  alias Contexla.Platform.Categorization.{Tag, ResourceTag}

  @tag_limit 20
  @supported_types ["application_instance"]

  # ── Catalog reads ───────────────────────────────────────────────────────────

  @doc "Returns the full shared tag catalog, ordered by display name."
  def list_tags(%UserContext{user: %User{}}) do
    Tag
    |> order_by([t], asc: fragment("lower(?)", t.name))
    |> Repo.all()
  end

  def list_tags(%UserContext{}), do: {:error, :unauthorized}

  # ── Single-resource reads ────────────────────────────────────────────────────

  @doc "Returns tags assigned to a single authorized resource."
  def list_resource_tags(%UserContext{user: %User{}} = ctx, resource_type, resource_id) do
    with :ok <- validate_resource_type(resource_type),
         {:ok, _instance} <- fetch_authorized_instance(ctx, resource_id) do
      tags =
        from(rt in ResourceTag,
          join: t in Tag,
          on: rt.tag_id == t.id,
          where: rt.resource_type == ^resource_type and rt.resource_id == ^resource_id,
          select: t,
          order_by: [asc: fragment("lower(?)", t.name)]
        )
        |> Repo.all()

      {:ok, tags}
    end
  end

  def list_resource_tags(%UserContext{}, _resource_type, _resource_id),
    do: {:error, :unauthorized}

  # ── Batch read (trusted internal caller) ────────────────────────────────────

  @doc """
  Returns a map of resource_id => [Tag] for a pre-authorized list of IDs.

  The caller (Applications IndexLive) has already obtained these IDs from
  `Applications.list_instances(ctx)`. This helper performs no authorization
  re-check; it validates only the resource type and ID format.
  """
  def list_tags_for_resources(%UserContext{user: %User{}}, resource_type, resource_ids)
      when is_list(resource_ids) do
    with :ok <- validate_resource_type(resource_type),
         :ok <- validate_resource_ids(resource_ids) do
      if resource_ids == [] do
        {:ok, %{}}
      else
        rows =
          from(rt in ResourceTag,
            join: t in Tag,
            on: rt.tag_id == t.id,
            where: rt.resource_type == ^resource_type and rt.resource_id in ^resource_ids,
            select: {rt.resource_id, t}
          )
          |> Repo.all()

        base = Map.new(resource_ids, &{&1, []})

        result =
          Enum.reduce(rows, base, fn {rid, tag}, acc ->
            Map.update(acc, rid, [tag], &[tag | &1])
          end)
          |> Map.new(fn {id, tags} ->
            {id, Enum.sort_by(tags, &String.downcase(&1.name))}
          end)

        {:ok, result}
      end
    end
  end

  def list_tags_for_resources(%UserContext{}, _resource_type, _resource_ids),
    do: {:error, :unauthorized}

  # ── Mutations ────────────────────────────────────────────────────────────────

  @doc "Assigns an existing catalog tag to an authorized resource."
  def assign_tag(%UserContext{user: %User{}} = ctx, resource_type, resource_id, tag_id) do
    with :ok <- validate_resource_type(resource_type),
         {:ok, _instance} <- fetch_authorized_instance(ctx, resource_id),
         {:ok, tag} <- get_tag(tag_id) do
      Repo.transaction(fn ->
        case do_assign_in_tx(ctx, resource_type, resource_id, tag) do
          {:ok, tag} -> tag
          {:error, reason} -> Repo.rollback(reason)
        end
      end)
      |> case do
        {:ok, tag} -> {:ok, tag}
        {:error, _} = err -> err
      end
    end
  end

  def assign_tag(%UserContext{}, _resource_type, _resource_id, _tag_id),
    do: {:error, :unauthorized}

  @doc "Removes a tag assignment from an authorized resource. No-op if not assigned."
  def remove_tag(%UserContext{user: %User{}} = ctx, resource_type, resource_id, tag_id) do
    with :ok <- validate_resource_type(resource_type),
         {:ok, _instance} <- fetch_authorized_instance(ctx, resource_id) do
      Repo.transaction(fn ->
        {count, _} =
          from(rt in ResourceTag,
            where:
              rt.resource_type == ^resource_type and
                rt.resource_id == ^resource_id and
                rt.tag_id == ^tag_id
          )
          |> Repo.delete_all()

        if count > 0 do
          case AuditLog.record(ctx, %{
                 action: "tag.unassigned",
                 resource_type: resource_type,
                 resource_id: resource_id,
                 application_instance_id: resource_id,
                 metadata: %{"tag_id" => tag_id}
               }) do
            {:ok, _} -> :ok
            {:error, reason} -> Repo.rollback({:audit_failed, reason})
          end
        else
          :ok
        end
      end)
      |> case do
        {:ok, :ok} -> :ok
        {:error, _} = err -> err
      end
    end
  end

  def remove_tag(%UserContext{}, _resource_type, _resource_id, _tag_id),
    do: {:error, :unauthorized}

  @doc """
  Finds or creates a catalog tag by name and assigns it to an authorized resource.

  Uses INSERT ... ON CONFLICT (normalized_name) DO NOTHING then SELECT to handle
  concurrent same-name creation without duplicating the catalog. Audits catalog
  creation only when the row was actually inserted by this call.
  """
  def create_and_assign_tag(%UserContext{user: %User{}} = ctx, resource_type, resource_id, name) do
    with :ok <- validate_resource_type(resource_type),
         {:ok, _instance} <- fetch_authorized_instance(ctx, resource_id) do
      Repo.transaction(fn ->
        case find_or_create_tag(ctx, name) do
          {:ok, tag} ->
            case do_assign_in_tx(ctx, resource_type, resource_id, tag) do
              {:ok, tag} -> tag
              {:error, reason} -> Repo.rollback(reason)
            end

          {:error, reason} ->
            Repo.rollback(reason)
        end
      end)
      |> case do
        {:ok, tag} -> {:ok, tag}
        {:error, _} = err -> err
      end
    end
  end

  def create_and_assign_tag(%UserContext{}, _resource_type, _resource_id, _name),
    do: {:error, :unauthorized}

  @doc """
  Atomically syncs tag assignments for a single resource in one transaction.

  Removes the given `remove_ids`, assigns the given existing `assign_ids`,
  and creates+assigns each name in `create_names`. All changes commit or all
  roll back together — no partial updates are possible.
  """
  def sync_instance_tags(
        %UserContext{user: %User{}} = ctx,
        resource_type,
        resource_id,
        remove_ids,
        assign_ids,
        create_names
      ) do
    with :ok <- validate_resource_type(resource_type),
         {:ok, _instance} <- fetch_authorized_instance(ctx, resource_id) do
      Repo.transaction(fn ->
        Enum.each(remove_ids, fn tag_id ->
          {count, _} =
            from(rt in ResourceTag,
              where:
                rt.resource_type == ^resource_type and
                  rt.resource_id == ^resource_id and
                  rt.tag_id == ^tag_id
            )
            |> Repo.delete_all()

          if count > 0 do
            case AuditLog.record(ctx, %{
                   action: "tag.unassigned",
                   resource_type: resource_type,
                   resource_id: resource_id,
                   application_instance_id: resource_id,
                   metadata: %{"tag_id" => tag_id}
                 }) do
              {:ok, _} -> :ok
              {:error, reason} -> Repo.rollback({:audit_failed, reason})
            end
          end
        end)

        Enum.each(assign_ids, fn tag_id ->
          with {:ok, tag} <- get_tag(tag_id),
               {:ok, _} <- do_assign_in_tx(ctx, resource_type, resource_id, tag) do
            :ok
          else
            {:error, reason} -> Repo.rollback(reason)
          end
        end)

        Enum.each(create_names, fn name ->
          with {:ok, tag} <- find_or_create_tag(ctx, name),
               {:ok, _} <- do_assign_in_tx(ctx, resource_type, resource_id, tag) do
            :ok
          else
            {:error, reason} -> Repo.rollback(reason)
          end
        end)
      end)
    end
  end

  def sync_instance_tags(
        %UserContext{},
        _resource_type,
        _resource_id,
        _removes,
        _assigns,
        _creates
      ),
      do: {:error, :unauthorized}

  @doc "Finds or creates a catalog tag by name without assigning it to any resource."
  def ensure_tag(%UserContext{user: %User{}} = ctx, name) do
    find_or_create_tag(ctx, name)
  end

  def ensure_tag(%UserContext{}, _name), do: {:error, :unauthorized}

  # ── Private helpers ──────────────────────────────────────────────────────────

  defp validate_resource_type(type) when type in @supported_types, do: :ok
  defp validate_resource_type(_), do: {:error, :unsupported_resource_type}

  defp validate_resource_ids(ids) do
    if Enum.all?(ids, &(is_binary(&1) and byte_size(&1) > 0)),
      do: :ok,
      else: {:error, :invalid_resource_ids}
  end

  defp fetch_authorized_instance(ctx, resource_id) do
    case Applications.fetch_instance(ctx, resource_id) do
      {:ok, _} = ok -> ok
      {:error, _} -> {:error, :resource_not_found}
    end
  end

  defp get_tag(tag_id) do
    case Repo.get(Tag, tag_id) do
      nil -> {:error, :tag_not_found}
      tag -> {:ok, tag}
    end
  end

  # ON CONFLICT DO NOTHING, then SELECT the winner. When a concurrent insert
  # beats us, our generated UUID won't match the fetched row's UUID — that
  # tells us whether a new catalog entry was actually created.
  defp find_or_create_tag(ctx, name) do
    changeset = Tag.changeset(%Tag{}, %{name: name})

    if changeset.valid? do
      normalized = Ecto.Changeset.get_field(changeset, :normalized_name)

      {:ok, candidate} =
        Repo.insert(changeset, on_conflict: :nothing, conflict_target: :normalized_name)

      tag = Repo.get_by!(Tag, normalized_name: normalized)

      if candidate.id == tag.id do
        case AuditLog.record(ctx, %{
               action: "tag.created",
               resource_type: "tag",
               resource_id: tag.id,
               metadata: %{"name" => tag.name}
             }) do
          {:ok, _} -> {:ok, tag}
          {:error, reason} -> {:error, {:audit_failed, reason}}
        end
      else
        {:ok, tag}
      end
    else
      {:error, changeset}
    end
  end

  # Must run inside an existing Repo.transaction. Acquires a FOR UPDATE lock
  # on the instance row to serialize concurrent assignment count checks.
  defp do_assign_in_tx(ctx, resource_type, resource_id, tag) do
    lock_id =
      from(i in Instance, where: i.id == ^resource_id, select: i.id, lock: "FOR UPDATE")
      |> Repo.one()

    if is_nil(lock_id) do
      {:error, :resource_not_found}
    else
      already_assigned =
        Repo.exists?(
          from(rt in ResourceTag,
            where:
              rt.resource_type == ^resource_type and
                rt.resource_id == ^resource_id and
                rt.tag_id == ^tag.id
          )
        )

      if already_assigned do
        {:ok, tag}
      else
        count =
          Repo.aggregate(
            from(rt in ResourceTag,
              where: rt.resource_type == ^resource_type and rt.resource_id == ^resource_id
            ),
            :count
          )

        if count >= @tag_limit do
          {:error, :tag_limit_exceeded}
        else
          attrs = %{tag_id: tag.id, resource_type: resource_type, resource_id: resource_id}

          case %ResourceTag{} |> ResourceTag.changeset(attrs) |> Repo.insert() do
            {:ok, _rt} ->
              case AuditLog.record(ctx, %{
                     action: "tag.assigned",
                     resource_type: resource_type,
                     resource_id: resource_id,
                     application_instance_id: resource_id,
                     metadata: %{"tag_id" => tag.id, "tag_name" => tag.name}
                   }) do
                {:ok, _} -> {:ok, tag}
                {:error, reason} -> {:error, {:audit_failed, reason}}
              end

            {:error, cs} ->
              {:error, cs}
          end
        end
      end
    end
  end
end
