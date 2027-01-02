defmodule Contexla.Platform.Secrets.Usages do
  @moduledoc "Secret usage assignment and lookup."

  import Ecto.Query

  alias Contexla.Platform.{Repo, AuditLog}
  alias Contexla.Platform.Identity.UserContext
  alias Contexla.Platform.Secrets.{Secret, SecretStore, Usage}

  @doc "Assigns a secret to a resource slot. Replaces any existing assignment for that slot."
  def assign(%UserContext{role: :admin} = ctx, secret_id, resource_type, resource_id, slot) do
    attrs = %{
      resource_type: resource_type,
      secret_id: secret_id,
      assignment_revision: Ecto.UUID.generate(),
      resource_id: resource_id,
      slot: slot,
      created_by_user_id: ctx.user.id
    }

    result =
      Repo.transaction(fn ->
        %{rows: [[assigned_at]]} = Repo.query!("SELECT clock_timestamp()")
        attrs = Map.put(attrs, :assigned_at, assigned_at)

        replace_slot =
          from u in Usage,
            update: [
              set: [
                secret_id: fragment("EXCLUDED.secret_id"),
                assignment_revision: fragment("EXCLUDED.assignment_revision"),
                assigned_at: fragment("clock_timestamp()"),
                created_by_user_id: fragment("EXCLUDED.created_by_user_id")
              ]
            ]

        case %Usage{}
             |> Usage.changeset(attrs)
             |> Repo.insert(
               on_conflict: replace_slot,
               conflict_target: [:resource_type, :resource_id, :slot],
               returning: true
             ) do
          {:ok, usage} ->
            case AuditLog.record(ctx, %{
                   action: "secret.assigned",
                   resource_type: "secret",
                   resource_id: secret_id,
                   metadata: %{resource_type: resource_type, resource_id: resource_id, slot: slot}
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

  def assign(%UserContext{}, _secret_id, _resource_type, _resource_id, _slot),
    do: {:error, :unauthorized}

  @doc "Removes a usage assignment. Does not delete the secret."
  def unassign(%UserContext{role: :admin} = ctx, resource_type, resource_id, slot) do
    result =
      Repo.transaction(fn ->
        {count, _} =
          from(u in Usage,
            where:
              u.resource_type == ^resource_type and
                u.resource_id == ^resource_id and
                u.slot == ^slot
          )
          |> Repo.delete_all()

        if count > 0 do
          case AuditLog.record(ctx, %{
                 action: "secret.unassigned",
                 resource_type: "secret_usage",
                 resource_id: "#{resource_type}/#{resource_id}/#{slot}",
                 metadata: %{resource_type: resource_type, resource_id: resource_id, slot: slot}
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

  def unassign(%UserContext{}, _resource_type, _resource_id, _slot), do: {:error, :unauthorized}

  @doc "Removes all usage assignments for a resource across all slots. Internal use only."
  def unassign_resource(resource_type, resource_id) do
    case Repo.transaction(fn ->
           {count, _} =
             from(u in Usage,
               where: u.resource_type == ^resource_type and u.resource_id == ^resource_id
             )
             |> Repo.delete_all()

           if count > 0 do
             case AuditLog.record_system(%{
                    action: "secret.usages_purged",
                    resource_type: resource_type,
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
  (`resource_type`, `resource_id`, `slot`). The usage is looked up
  internally — no opaque UUID is accepted from the caller.
  Checks the secret is active and not expired.

  Returns `{:ok, payload, version}` or `{:error, :not_found | :disabled | :expired}`.
  """
  def resolve_for_use(resource_type, resource_id, slot) do
    with {:ok, %Usage{} = usage} <- get_for_slot(resource_type, resource_id, slot),
         {:ok, %Secret{} = secret} <- SecretStore.get(usage.secret_id),
         :ok <- check_active(secret) do
      AuditLog.record_system(%{
        action: "secret.resolved",
        resource_type: "secret",
        resource_id: secret.id,
        metadata: %{
          version: secret.version,
          resource_type: resource_type,
          resource_id: resource_id,
          slot: slot
        }
      })

      {:ok, secret.encrypted_value, secret.version}
    else
      {:error, :not_found} = err ->
        AuditLog.record_system(%{
          action: "secret.resolve_denied",
          resource_type: resource_type,
          resource_id: resource_id,
          metadata: %{slot: slot, reason: "not_found"}
        })

        err

      {:error, :disabled} = err ->
        AuditLog.record_system(%{
          action: "secret.resolve_denied",
          resource_type: resource_type,
          resource_id: resource_id,
          metadata: %{slot: slot, reason: "disabled"}
        })

        err

      {:error, :expired} = err ->
        AuditLog.record_system(%{
          action: "secret.resolve_denied",
          resource_type: resource_type,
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

  @doc """
  Atomically resolves a Secret's payload, version, and slot identity in one transaction.

  Returns `{:ok, payload, version, secret_id}` or
  `{:error, :not_found | :disabled | :expired}`.

  Use this wherever a caller needs both the payload/version and the secret_id
  for subsequent CAS writes — reading them separately creates a TOCTOU gap.
  """
  def resolve_slot_with_identity(resource_type, resource_id, slot) do
    Repo.transaction(fn ->
      with {:ok, %Usage{secret_id: secret_id}} <- get_for_slot(resource_type, resource_id, slot),
           {:ok, %Secret{} = secret} <- SecretStore.get(secret_id),
           :ok <- check_active(secret) do
        {secret.encrypted_value, secret.version, secret_id}
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
    |> case do
      {:ok, {payload, version, secret_id}} -> {:ok, payload, version, secret_id}
      {:error, _} = err -> err
    end
  end

  @doc "Resolves a slot's value and assignment identity from the same database snapshot."
  def resolve_slot_revision(resource_type, resource_id, slot) do
    result =
      Repo.one(
        from usage in Usage,
          join: secret in Secret,
          on: secret.id == usage.secret_id,
          where:
            usage.resource_type == ^resource_type and usage.resource_id == ^resource_id and
              usage.slot == ^slot,
          select: {secret, usage.assignment_revision, usage.assigned_at, usage.inserted_at}
      )

    case result do
      {%Secret{} = secret, revision, assigned_at, inserted_at} ->
        effective_at = assigned_at || inserted_at

        effective_at =
          if secret.version > 1 and DateTime.after?(secret.updated_at, effective_at),
            do: secret.updated_at,
            else: effective_at

        with :ok <- check_active(secret),
             do: {:ok, secret.encrypted_value, secret.id, secret.version, revision, effective_at}

      nil ->
        {:error, :not_found}
    end
  end

  @doc "Gets the usage for a specific resource slot, if any."
  def get_for_slot(resource_type, resource_id, slot) do
    case Repo.get_by(Usage, resource_type: resource_type, resource_id: resource_id, slot: slot) do
      nil -> {:error, :not_found}
      usage -> {:ok, usage}
    end
  end

  @doc """
  System-level atomic replacement of a Secret value via resource slot.

  For use by automated processes (OAuth token refresh) that run without a
  UserContext. Looks up the usage by resource identity, checks the slot is
  not disabled, and atomically replaces the value using optimistic concurrency.

  `expected_secret_id` is optional. When provided, the transaction verifies
  that the slot still points to the same Secret that was read before the
  operation started, guarding against slot reassignment between reads.

  Returns `{:ok, new_version}` or
  `{:error, :not_found | :disabled | :version_mismatch | :version_conflict | :secret_id_mismatch}`.
  """
  def system_replace_for_use(
        resource_type,
        resource_id,
        slot,
        new_payload,
        expected_version,
        expected_secret_id \\ nil
      )
      when is_map(new_payload) do
    Repo.transaction(fn ->
      with {:ok, %Usage{} = usage} <- get_for_slot(resource_type, resource_id, slot),
           :ok <- check_secret_id(usage, expected_secret_id),
           {:ok, %Secret{} = secret} <- SecretStore.get(usage.secret_id),
           :ok <- check_not_disabled(secret),
           :ok <- check_version(secret, expected_version) do
        result =
          try do
            secret |> Secret.replace_changeset(new_payload) |> Repo.update()
          rescue
            Ecto.StaleEntryError -> {:error, :version_conflict}
          end

        case result do
          {:ok, updated} ->
            _ =
              AuditLog.record_system(%{
                action: "secret.value_replaced_by_system",
                resource_type: "secret",
                resource_id: secret.id,
                metadata: %{
                  version: updated.version,
                  resource_type: resource_type,
                  resource_id: resource_id,
                  slot: slot
                }
              })

            updated.version

          {:error, :version_conflict} ->
            Repo.rollback(:version_conflict)

          {:error, _} ->
            Repo.rollback(:replace_failed)
        end
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
    |> case do
      {:ok, version} -> {:ok, version}
      {:error, _} = err -> err
    end
  end

  @doc """
  Admin-managed replacement of a Secret value via resource slot.

  Looks up the usage, reads the current version, and delegates to
  `SecretStore.replace_value/4`. The version check is handled internally
  so callers do not need to track it.
  """
  def replace_for_slot(
        %UserContext{role: :admin} = ctx,
        resource_type,
        resource_id,
        slot,
        new_payload
      ) do
    with {:ok, %Usage{} = usage} <- get_for_slot(resource_type, resource_id, slot),
         {:ok, %Secret{} = secret} <- SecretStore.get(usage.secret_id) do
      SecretStore.replace_value(ctx, secret.id, new_payload, secret.version)
    end
  end

  def replace_for_slot(%UserContext{}, _resource_type, _resource_id, _slot, _payload),
    do: {:error, :unauthorized}

  # ── Private ──────────────────────────────────────────────────────────────────

  defp check_secret_id(_usage, nil), do: :ok
  defp check_secret_id(%Usage{secret_id: id}, id), do: :ok
  defp check_secret_id(%Usage{}, _), do: {:error, :secret_id_mismatch}

  defp check_not_disabled(%Secret{disabled_at: nil}), do: :ok
  defp check_not_disabled(%Secret{}), do: {:error, :disabled}

  defp check_version(%Secret{version: v}, v), do: :ok
  defp check_version(%Secret{}, _), do: {:error, :version_mismatch}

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
