defmodule Contexla.Platform.Secrets.Usages do
  @moduledoc "Secret usage assignment and lookup."

  import Ecto.Query

  alias Contexla.Platform.{Repo, AuditLog}
  alias Contexla.Platform.Identity.UserContext
  alias Contexla.Platform.Secrets.{Secret, SecretStore, Usage}

  @doc "Assigns a secret to a resource slot. Replaces any existing assignment for that slot."
  def assign(%UserContext{role: :admin} = ctx, secret_id, resource_kind, resource_id, slot) do
    attrs = %{
      secret_id: secret_id,
      resource_kind: resource_kind,
      resource_id: resource_id,
      slot: slot,
      created_by_user_id: ctx.user.id
    }

    result =
      Repo.transaction(fn ->
        case %Usage{}
             |> Usage.changeset(attrs)
             |> Repo.insert(
               on_conflict: {:replace, [:secret_id, :created_by_user_id]},
               conflict_target: [:resource_kind, :resource_id, :slot],
               returning: true
             ) do
          {:ok, usage} ->
            case AuditLog.record(ctx, %{
                   action: "secret.assigned",
                   resource_type: "secret",
                   resource_id: secret_id,
                   metadata: %{resource_kind: resource_kind, resource_id: resource_id, slot: slot}
                 }) do
              {:ok, _} -> usage
              {:error, reason} -> Repo.rollback({:audit_failed, reason})
            end

          {:error, changeset} ->
            Repo.rollback(changeset)
        end
      end)

    case result do
      {:ok, usage} -> {:ok, usage}
      {:error, _} = err -> err
    end
  end

  def assign(%UserContext{}, _secret_id, _resource_kind, _resource_id, _slot),
    do: {:error, :unauthorized}

  @doc "Removes a usage assignment. Does not delete the secret."
  def unassign(%UserContext{role: :admin} = ctx, resource_kind, resource_id, slot) do
    result =
      Repo.transaction(fn ->
        {count, _} =
          from(u in Usage,
            where:
              u.resource_kind == ^resource_kind and
                u.resource_id == ^resource_id and
                u.slot == ^slot
          )
          |> Repo.delete_all()

        if count > 0 do
          case AuditLog.record(ctx, %{
                 action: "secret.unassigned",
                 resource_type: "secret_usage",
                 resource_id: "#{resource_kind}/#{resource_id}/#{slot}",
                 metadata: %{resource_kind: resource_kind, resource_id: resource_id, slot: slot}
               }) do
            {:ok, _} -> :ok
            {:error, reason} -> Repo.rollback({:audit_failed, reason})
          end
        else
          :ok
        end
      end)

    case result do
      {:ok, :ok} -> :ok
      {:error, _} = err -> err
    end
  end

  def unassign(%UserContext{}, _resource_kind, _resource_id, _slot), do: {:error, :unauthorized}

  @doc "Removes all usage assignments for a resource across all slots. Internal use only."
  def unassign_resource(resource_kind, resource_id) do
    case Repo.transaction(fn ->
           {count, _} =
             from(u in Usage,
               where: u.resource_kind == ^resource_kind and u.resource_id == ^resource_id
             )
             |> Repo.delete_all()

           if count > 0 do
             case AuditLog.record_system(%{
                    action: "secret.usages_purged",
                    resource_type: resource_kind,
                    resource_id: resource_id,
                    metadata: %{count: count}
                  }) do
               {:ok, _} -> :ok
               {:error, reason} -> Repo.rollback({:audit_failed, reason})
             end
           else
             :ok
           end
         end) do
      {:ok, :ok} -> :ok
      {:error, _} = err -> err
    end
  end

  @doc "Lists all usages for a given secret."
  def list_for_secret(%UserContext{role: :admin}, secret_id) do
    from(u in Usage, where: u.secret_id == ^secret_id, order_by: [asc: u.inserted_at])
    |> Repo.all()
  end

  def list_for_secret(%UserContext{}, _secret_id), do: {:error, :unauthorized}

  @doc "Returns the usage count for a secret."
  def count_for_secret(secret_id) do
    from(u in Usage, where: u.secret_id == ^secret_id)
    |> Repo.aggregate(:count)
  end

  @doc """
  Resolves the secret payload for an execution context.

  Callers supply the resource identity they are executing for
  (`resource_kind`, `resource_id`, `slot`). The usage is looked up
  internally — no opaque UUID is accepted from the caller.
  Checks the secret is active and not expired.

  Returns `{:ok, payload, version}` or `{:error, :not_found | :disabled | :expired}`.
  """
  def resolve_for_use(resource_kind, resource_id, slot) do
    with {:ok, %Usage{} = usage} <- get_for_slot(resource_kind, resource_id, slot),
         {:ok, %Secret{} = secret} <- SecretStore.get(usage.secret_id),
         :ok <- check_active(secret) do
      AuditLog.record_system(%{
        action: "secret.resolved",
        resource_type: "secret",
        resource_id: secret.id,
        metadata: %{version: secret.version, resource_kind: resource_kind, resource_id: resource_id, slot: slot}
      })

      {:ok, secret.encrypted_value, secret.version}
    else
      {:error, :not_found} = err ->
        AuditLog.record_system(%{
          action: "secret.resolve_denied",
          resource_type: resource_kind,
          resource_id: resource_id,
          metadata: %{slot: slot, reason: "not_found"}
        })

        err

      {:error, :disabled} = err ->
        AuditLog.record_system(%{
          action: "secret.resolve_denied",
          resource_type: resource_kind,
          resource_id: resource_id,
          metadata: %{slot: slot, reason: "disabled"}
        })

        err

      {:error, :expired} = err ->
        AuditLog.record_system(%{
          action: "secret.resolve_denied",
          resource_type: resource_kind,
          resource_id: resource_id,
          metadata: %{slot: slot, reason: "expired"}
        })

        err
    end
  end

  @doc "Gets a single usage by id."
  def get_usage(id) do
    case Repo.get(Usage, id) do
      nil -> {:error, :not_found}
      usage -> {:ok, usage}
    end
  end

  @doc "Gets the usage for a specific resource slot, if any."
  def get_for_slot(resource_kind, resource_id, slot) do
    case Repo.get_by(Usage, resource_kind: resource_kind, resource_id: resource_id, slot: slot) do
      nil -> {:error, :not_found}
      usage -> {:ok, usage}
    end
  end

  # ── Private ──────────────────────────────────────────────────────────────────

  defp check_active(%Secret{disabled_at: disabled_at}) when not is_nil(disabled_at) do
    {:error, :disabled}
  end

  defp check_active(%Secret{expires_at: expires_at}) when not is_nil(expires_at) do
    if DateTime.compare(expires_at, DateTime.utc_now(:second)) == :gt,
      do: :ok,
      else: {:error, :expired}
  end

  defp check_active(%Secret{}), do: :ok
end
