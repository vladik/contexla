defmodule Contexla.Platform.Secrets.SecretStore do
  @moduledoc "Secret persistence and lifecycle operations."

  import Ecto.Query

  alias Contexla.Platform.{Repo, AuditLog}
  alias Contexla.Platform.Identity.UserContext
  alias Contexla.Platform.Secrets.Secret

  @doc "Returns metadata-only projections (no decryption) for all secrets."
  def list_metadata(%UserContext{role: :admin}) do
    from(s in Secret,
      select: %{
        id: s.id,
        name: s.name,
        description: s.description,
        version: s.version,
        expires_at: s.expires_at,
        disabled_at: s.disabled_at,
        inserted_at: s.inserted_at,
        updated_at: s.updated_at,
        created_by_user_id: s.created_by_user_id
      },
      order_by: [asc: s.name]
    )
    |> Repo.all()
  end

  def list_metadata(%UserContext{}), do: {:error, :unauthorized}

  @doc "Returns metadata-only projection for a single secret. Never decrypts."
  def get_metadata(%UserContext{role: :admin}, id) do
    from(s in Secret,
      where: s.id == ^id,
      select: %{
        id: s.id,
        name: s.name,
        description: s.description,
        version: s.version,
        expires_at: s.expires_at,
        disabled_at: s.disabled_at,
        inserted_at: s.inserted_at,
        updated_at: s.updated_at,
        created_by_user_id: s.created_by_user_id
      }
    )
    |> Repo.one()
    |> case do
      nil -> {:error, :not_found}
      row -> {:ok, row}
    end
  end

  def get_metadata(%UserContext{}, _id), do: {:error, :unauthorized}

  @doc "Fetches the full secret struct including encrypted_value. For internal use by Usages.resolve_for_use/3."
  def get(id) do
    case Repo.get(Secret, id) do
      nil -> {:error, :not_found}
      secret -> {:ok, secret}
    end
  end

  def get!(id), do: Repo.get!(Secret, id)

  @doc "Creates a new secret. Requires admin UserContext. Returns metadata (no encrypted_value)."
  def create(%UserContext{role: :admin} = ctx, attrs, payload) when is_map(payload) do
    normalized = for {k, v} <- attrs, into: %{}, do: {to_string(k), v}
    attrs_with_user = Map.put(normalized, "created_by_user_id", ctx.user.id)

    changeset =
      %Secret{}
      |> Secret.create_changeset(attrs_with_user, payload)

    Repo.transaction(fn ->
      case Repo.insert(changeset) do
        {:ok, secret} ->
          {:ok, _} =
            AuditLog.record(ctx, %{
              action: "secret.created",
              resource_type: "secret",
              resource_id: secret.id,
              metadata: %{name: secret.name}
            })

          metadata_map(secret)

        {:error, cs} ->
          Repo.rollback(cs)
      end
    end)
  end

  def create(%UserContext{}, _attrs, _payload), do: {:error, :unauthorized}

  @doc "Replaces the encrypted value and increments version. Atomic via optimistic lock. Returns metadata."
  def replace_value(%UserContext{role: :admin} = ctx, id, payload, expected_version)
      when is_map(payload) do
    Repo.transaction(fn ->
      case get(id) do
        {:ok, secret} ->
          if secret.version != expected_version do
            Repo.rollback(:version_conflict)
          else
            updated_result =
              try do
                secret |> Secret.replace_changeset(payload) |> Repo.update()
              rescue
                Ecto.StaleEntryError -> {:error, :version_conflict}
              end

            case updated_result do
              {:ok, updated} ->
                {:ok, _} =
                  AuditLog.record(ctx, %{
                    action: "secret.value_replaced",
                    resource_type: "secret",
                    resource_id: id,
                    metadata: %{version: updated.version}
                  })

                metadata_map(updated)

              {:error, :version_conflict} ->
                Repo.rollback(:version_conflict)

              {:error, _changeset} = err ->
                Repo.rollback(err)
            end
          end

        {:error, reason} ->
          Repo.rollback(reason)
      end
    end)
  end

  def replace_value(%UserContext{}, _id, _payload, _expected_version), do: {:error, :unauthorized}

  @doc "Updates metadata fields only (name, description, expires_at). Returns metadata."
  def update_metadata(%UserContext{role: :admin} = ctx, id, attrs) do
    normalized = for {k, v} <- attrs, into: %{}, do: {to_string(k), v}

    Repo.transaction(fn ->
      case get(id) do
        {:ok, secret} ->
          case secret |> Secret.metadata_changeset(normalized) |> Repo.update() do
            {:ok, updated} ->
              {:ok, _} =
                AuditLog.record(ctx, %{
                  action: "secret.updated",
                  resource_type: "secret",
                  resource_id: id,
                  metadata: %{}
                })

              metadata_map(updated)

            {:error, cs} ->
              Repo.rollback(cs)
          end

        {:error, reason} ->
          Repo.rollback(reason)
      end
    end)
  end

  def update_metadata(%UserContext{}, _id, _attrs), do: {:error, :unauthorized}

  @doc "Disables a secret globally. Prevents subsequent resolution."
  def disable(%UserContext{role: :admin} = ctx, id) do
    result =
      Repo.transaction(fn ->
        case get(id) do
          {:ok, secret} ->
            secret
            |> Ecto.Changeset.change(disabled_at: DateTime.utc_now(:second))
            |> Repo.update!()

            {:ok, _} =
              AuditLog.record(ctx, %{
                action: "secret.disabled",
                resource_type: "secret",
                resource_id: id,
                metadata: %{}
              })

            :ok

          {:error, reason} ->
            Repo.rollback(reason)
        end
      end)

    case result do
      {:ok, :ok} -> :ok
      {:error, _} = err -> err
    end
  end

  def disable(%UserContext{}, _id), do: {:error, :unauthorized}

  @doc "Re-enables a disabled secret."
  def enable(%UserContext{role: :admin} = ctx, id) do
    result =
      Repo.transaction(fn ->
        case get(id) do
          {:ok, secret} ->
            secret |> Ecto.Changeset.change(disabled_at: nil) |> Repo.update!()

            {:ok, _} =
              AuditLog.record(ctx, %{
                action: "secret.enabled",
                resource_type: "secret",
                resource_id: id,
                metadata: %{}
              })

            :ok

          {:error, reason} ->
            Repo.rollback(reason)
        end
      end)

    case result do
      {:ok, :ok} -> :ok
      {:error, _} = err -> err
    end
  end

  def enable(%UserContext{}, _id), do: {:error, :unauthorized}

  @doc "Deletes a secret. Returns {:error, :has_usages} if any assignments exist."
  def delete(%UserContext{role: :admin} = ctx, id) do
    result =
      Repo.transaction(fn ->
        case get(id) do
          {:ok, secret} ->
            changeset =
              secret
              |> Ecto.Changeset.change()
              |> Ecto.Changeset.no_assoc_constraint(:usages,
                name: :secret_usages_secret_id_fkey,
                message: "has existing usages"
              )

            case Repo.delete(changeset) do
              {:ok, _} ->
                {:ok, _} =
                  AuditLog.record(ctx, %{
                    action: "secret.deleted",
                    resource_type: "secret",
                    resource_id: id,
                    metadata: %{}
                  })

                :ok

              {:error, %Ecto.Changeset{errors: errors}} ->
                if Keyword.has_key?(errors, :usages),
                  do: Repo.rollback(:has_usages),
                  else: Repo.rollback(:delete_failed)

              {:error, _} ->
                Repo.rollback(:delete_failed)
            end

          {:error, reason} ->
            Repo.rollback(reason)
        end
      end)

    case result do
      {:ok, :ok} -> :ok
      {:error, :has_usages} -> {:error, :has_usages}
      {:error, _} = err -> err
    end
  end

  def delete(%UserContext{}, _id), do: {:error, :unauthorized}

  # ── Private ──────────────────────────────────────────────────────────────────

  defp metadata_map(secret) do
    %{
      id: secret.id,
      name: secret.name,
      description: secret.description,
      version: secret.version,
      expires_at: secret.expires_at,
      disabled_at: secret.disabled_at,
      inserted_at: secret.inserted_at,
      updated_at: secret.updated_at,
      created_by_user_id: secret.created_by_user_id
    }
  end
end
