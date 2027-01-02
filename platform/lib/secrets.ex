defmodule Contexla.Platform.Secrets do
  @moduledoc """
  Installation-level encrypted credential store.

  A Secret is a named resource containing an entirely encrypted JSON object.
  Values are written and rotated once; authorized consumers store only the
  usage ID and resolve the payload at execution time.

  ## Authorization
  - Management (create/update/assign/disable/delete) requires admin role.
  - `resolve_for_use/3` is called by domain execution paths at execution time.
    Callers supply the resource identity they are executing for; no opaque UUID
    is accepted from outside the domain.
  - No "read secret value" operation is exposed to Applications, Tools, Agents,
    or MCP clients.

  ## Encryption
  Values are encrypted with `Secrets.EncryptedMap` (AES-256-GCM). The root key
  is managed by `Secrets.EncryptionKey` and must be loaded before Repo access
  that needs decryption.
  """

  import Ecto.Query, only: [from: 2]

  alias Contexla.Platform.{Repo}
  alias Contexla.Platform.Identity.UserContext
  alias Contexla.Platform.Secrets.{SecretStore, Usages, Usage}

  # ── Key management ──────────────────────────────────────────────────────────

  defdelegate ensure_encryption_key_loaded!,
    to: Contexla.Platform.Secrets.EncryptionKey,
    as: :ensure_loaded!

  defdelegate encryption_key_source,
    to: Contexla.Platform.Secrets.EncryptionKey,
    as: :source

  defdelegate encryption_key_path,
    to: Contexla.Platform.Secrets.EncryptionKey,
    as: :key_path

  # ── Secret lifecycle ────────────────────────────────────────────────────────

  defdelegate list_metadata(ctx), to: SecretStore
  defdelegate get_metadata(ctx, id), to: SecretStore
  defdelegate create(ctx, attrs, payload), to: SecretStore
  defdelegate update_metadata(ctx, id, attrs), to: SecretStore
  defdelegate enable(ctx, id), to: SecretStore
  defdelegate delete(ctx, id), to: SecretStore

  @doc "Replaces the secret value and invalidates cached sessions for all connection consumers."
  def replace_value(ctx, id, payload, expected_version) do
    case SecretStore.replace_value(ctx, id, payload, expected_version) do
      {:ok, _} = ok ->
        invalidate_connection_sessions(id)
        ok

      err ->
        err
    end
  end

  @doc "Disables a secret and invalidates cached sessions for all connection consumers."
  def disable(ctx, id) do
    case SecretStore.disable(ctx, id) do
      :ok ->
        invalidate_connection_sessions(id)
        :ok

      err ->
        err
    end
  end

  # ── Usage assignment ────────────────────────────────────────────────────────

  defdelegate assign(ctx, secret_id, resource_type, resource_id, slot), to: Usages
  defdelegate unassign(ctx, resource_type, resource_id, slot), to: Usages
  defdelegate unassign_resource(resource_type, resource_id), to: Usages
  defdelegate list_usages(ctx, secret_id), to: Usages, as: :list_for_secret
  defdelegate resolve_for_use(resource_type, resource_id, slot), to: Usages
  defdelegate resolve_slot_with_identity(resource_type, resource_id, slot), to: Usages
  defdelegate resolve_slot_revision(resource_type, resource_id, slot), to: Usages
  defdelegate get_usage_for_slot(resource_type, resource_id, slot), to: Usages, as: :get_for_slot

  defdelegate system_replace_for_use(resource_type, resource_id, slot, payload, expected_version),
    to: Usages

  defdelegate system_replace_for_use(
                resource_type,
                resource_id,
                slot,
                payload,
                expected_version,
                expected_secret_id
              ),
              to: Usages

  defdelegate replace_for_slot(ctx, resource_type, resource_id, slot, payload), to: Usages

  # ── Private ─────────────────────────────────────────────────────────────────

  defp invalidate_connection_sessions(secret_id) do
    connection_ids =
      from(u in Usage,
        where: u.secret_id == ^secret_id and u.resource_type == "connection",
        select: u.resource_id
      )
      |> Repo.all()

    Enum.each(connection_ids, fn conn_id ->
      Phoenix.PubSub.broadcast(
        Contexla.PubSub,
        "connection_sessions",
        {:close_session, conn_id}
      )
    end)
  end

  # ── Picker support (admin UI) ───────────────────────────────────────────────

  @doc "Returns [{name, id}] tuples for use in select/picker components."
  def picker_options(%UserContext{role: :admin} = ctx) do
    ctx
    |> SecretStore.list_metadata()
    |> Enum.reject(& &1.disabled_at)
    |> Enum.map(&{&1.name, &1.id})
  end

  def picker_options(_ctx), do: []
end
