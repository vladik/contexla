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
    case Repo.get(Secret, id) do
      nil -> {:error, :not_found}
      secret -> {:ok, metadata_map(secret)}
    end
  end

  def get_metadata(%UserContext{}, _id), do: {:error, :unauthorized}

  @doc "Fetches the full secret struct including encrypted_value. For internal use by Usages.resolve_for_use/1."
  def get(id) do
    case Repo.get(Secret, id) do
      nil -> {:error, :not_found}
      secret -> {:ok, secret}
    end
  end

  def get!(id), do: Repo.get!(Secret, id)

  @doc "Creates a new secret. Requires admin UserContext."
  def create(%UserContext{role: :admin} = ctx, attrs, payload) when is_map(payload) do
    result =
      %Secret{}
      |> Secret.create_changeset(Map.put(attrs, :created_by_user_id, ctx.user.id), payload)
      |> Repo.insert()

    case result do
      {:ok, secret} ->
        AuditLog.record(ctx, %{
          action: "secret.created",
          resource_type: "secret",
          resource_id: secret.id,
          metadata: %{name: secret.name}
        })

        {:ok, secret}

      {:error, _} = err ->
        err
    end
  end

  def create(%UserContext{}, _attrs, _payload), do: {:error, :unauthorized}

  @doc "Replaces the encrypted value and increments version. Checks expected_version to prevent lost updates."
  def replace_value(%UserContext{role: :admin} = ctx, id, payload, expected_version)
      when is_map(payload) do
    with {:ok, secret} <- get(id) do
      if secret.version != expected_version do
        {:error, :version_conflict}
      else
        result = secret |> Secret.replace_changeset(payload) |> Repo.update()

        case result do
          {:ok, updated} ->
            AuditLog.record(ctx, %{
              action: "secret.value_replaced",
              resource_type: "secret",
              resource_id: id,
              metadata: %{version: updated.version}
            })

            {:ok, updated}

          {:error, _} = err ->
            err
        end
      end
    end
  end

  def replace_value(%UserContext{}, _id, _payload, _expected_version), do: {:error, :unauthorized}

  @doc "Updates metadata fields only (name, description, expires_at)."
  def update_metadata(%UserContext{role: :admin} = ctx, id, attrs) do
    with {:ok, secret} <- get(id) do
      result = secret |> Secret.metadata_changeset(attrs) |> Repo.update()

      case result do
        {:ok, updated} ->
          AuditLog.record(ctx, %{
            action: "secret.updated",
            resource_type: "secret",
            resource_id: id,
            metadata: %{}
          })

          {:ok, updated}

        {:error, _} = err ->
          err
      end
    end
  end

  def update_metadata(%UserContext{}, _id, _attrs), do: {:error, :unauthorized}

  @doc "Disables a secret globally. Prevents subsequent resolution."
  def disable(%UserContext{role: :admin} = ctx, id) do
    with {:ok, secret} <- get(id) do
      result =
        secret
        |> Ecto.Changeset.change(disabled_at: DateTime.utc_now(:second))
        |> Repo.update()

      case result do
        {:ok, _} ->
          AuditLog.record(ctx, %{
            action: "secret.disabled",
            resource_type: "secret",
            resource_id: id,
            metadata: %{}
          })

          :ok

        {:error, _} = err ->
          err
      end
    end
  end

  def disable(%UserContext{}, _id), do: {:error, :unauthorized}

  @doc "Re-enables a disabled secret."
  def enable(%UserContext{role: :admin} = ctx, id) do
    with {:ok, secret} <- get(id) do
      result = secret |> Ecto.Changeset.change(disabled_at: nil) |> Repo.update()

      case result do
        {:ok, _} ->
          AuditLog.record(ctx, %{
            action: "secret.enabled",
            resource_type: "secret",
            resource_id: id,
            metadata: %{}
          })

          :ok

        {:error, _} = err ->
          err
      end
    end
  end

  def enable(%UserContext{}, _id), do: {:error, :unauthorized}

  @doc "Deletes a secret. Fails if any usages exist (FK :restrict)."
  def delete(%UserContext{role: :admin} = ctx, id) do
    with {:ok, secret} <- get(id) do
      case Repo.delete(secret) do
        {:ok, _} ->
          AuditLog.record(ctx, %{
            action: "secret.deleted",
            resource_type: "secret",
            resource_id: id,
            metadata: %{}
          })

          :ok

        {:error, %Ecto.Changeset{errors: errors}} ->
          if Keyword.has_key?(errors, :secret_id),
            do: {:error, :has_usages},
            else: {:error, :delete_failed}

        {:error, _} ->
          {:error, :delete_failed}
      end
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
