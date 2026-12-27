defmodule Contexla.Platform.Credentials do
  @moduledoc """
  Generic platform credential store.

  Provides encrypted storage for secrets (API tokens, passwords, signing keys)
  that must not appear in plaintext in application configs or tool invocation
  inputs. Callers receive an opaque reference string in the form
  `"$secret:<uuid>"`. That reference is what gets stored in configs and tool
  inputs; the DispatchWorker resolves it at execution time, verifying that the
  requesting instance is authorized to use the credential.

  ## Reference convention

  Any string value starting with "$secret:" is a credential reference. The
  DispatchWorker recursively scans tool invocation inputs and replaces all such
  references with their actual values immediately before execution. The resolved
  values exist only in memory for the duration of the tool call.

  ## Authorization

  Each credential carries both `access_mode` and `authorized_instance_ids`,
  mirroring the access control model used by Browsing profiles:

  - `access_mode: :shared` — any instance may resolve the credential.
  - `access_mode: :restricted, authorized_instance_ids: []` — nobody has access
    (e.g. the last authorized instance was removed from the owning profile).
  - `access_mode: :restricted, authorized_instance_ids: [...]` — only listed
    instance IDs may resolve the credential.

  Credentials should always carry the same access_mode and authorized_instance_ids
  as their owning profile. The Browsing domain keeps them in sync via
  `update_authorization_for_resource/4`.

  ## Encryption

  Values are encrypted using `EctoEncryptedMap` (AES-256-GCM) with the
  platform encryption key. This is the same mechanism used by Connections and
  Notification recipients.
  """

  import Ecto.Query

  alias Contexla.Platform.{Repo, Credentials.Credential}

  @ref_prefix "$secret:"

  @doc """
  Stores a secret value and returns its opaque reference string `"$secret:<uuid>"`.

  `resource_type` identifies the owning domain (e.g. `"identity_profile"`).
  `resource_id` is optional — useful for cleanup when a resource is deleted.
  `key` names the credential within its resource (e.g. `"bearer_token"`).

  Options:
  - `:access_mode` — `:shared` or `:restricted` (default `:restricted`).
  - `:authorized_instance_ids` — list of instance IDs that may resolve this
    credential when `access_mode: :restricted`. Defaults to `[]` (nobody).
  """
  @spec store(String.t(), binary() | nil, String.t(), String.t()) ::
          {:ok, String.t()} | {:error, term()}
  @spec store(String.t(), binary() | nil, String.t(), String.t(), keyword()) ::
          {:ok, String.t()} | {:error, term()}
  def store(resource_type, resource_id \\ nil, key, value) when is_binary(value),
    do: store(resource_type, resource_id, key, value, [])

  def store(resource_type, resource_id, key, value, opts)
      when is_binary(value) and is_list(opts) do
    attrs = %{
      resource_type: resource_type,
      resource_id: resource_id,
      key: key,
      value: %{"v" => value},
      access_mode: Keyword.get(opts, :access_mode, :restricted),
      authorized_instance_ids: Keyword.get(opts, :authorized_instance_ids, [])
    }

    case %Credential{} |> Credential.changeset(attrs) |> Repo.insert() do
      {:ok, cred} -> {:ok, @ref_prefix <> cred.id}
      {:error, _} = err -> err
    end
  end

  @doc """
  Replaces any existing credential for a resource+key with a new value.

  Deletes the previous credential for `resource_type + resource_id + key` and
  then stores the new value. This ensures credential rotation leaves no
  accessible stale secret. Accepts the same options as `store/5`.

  Falls back to `store/5` when `resource_id` is nil.
  """
  @spec replace(String.t(), binary() | nil, String.t(), String.t()) ::
          {:ok, String.t()} | {:error, term()}
  @spec replace(String.t(), binary() | nil, String.t(), String.t(), keyword()) ::
          {:ok, String.t()} | {:error, term()}
  def replace(resource_type, resource_id \\ nil, key, value) when is_binary(value),
    do: replace(resource_type, resource_id, key, value, [])

  def replace(resource_type, resource_id, key, value, opts)
      when is_binary(value) and is_list(opts) do
    # Wrapped in a transaction so delete + insert are atomic whether called
    # standalone or nested inside an existing Browsing transaction.
    Repo.transaction(fn ->
      if resource_id do
        from(c in Credential,
          where:
            c.resource_type == ^resource_type and
              c.resource_id == ^resource_id and
              c.key == ^key
        )
        |> Repo.delete_all()
      end

      case store(resource_type, resource_id, key, value, opts) do
        {:ok, ref} -> ref
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  @doc """
  Resolves a `"$secret:<uuid>"` reference to its actual value.

  `instance_id` is the application instance requesting the credential. The
  credential's `access_mode` and `authorized_instance_ids` are checked before
  returning the value:

  - `access_mode: :shared` — any instance (including nil) may resolve.
  - `access_mode: :restricted, authorized_instance_ids: []` — nobody has access.
  - `access_mode: :restricted, authorized_instance_ids: [...]` — only listed IDs.

  Returns `{:error, :invalid_ref}` for malformed refs, `{:error, :not_found}`
  for unknown IDs, `{:error, :expired}` for expired entries, and
  `{:error, :unauthorized}` when the instance does not have access.
  """
  @spec resolve(String.t(), binary() | nil) ::
          {:ok, String.t()}
          | {:error, :not_found | :expired | :invalid_ref | :unauthorized}
  def resolve(ref, instance_id \\ nil)

  def resolve(@ref_prefix <> id, instance_id) do
    with {:ok, _} <- validate_uuid(id),
         {:ok, cred} <- fetch_unexpired(id) do
      check_authorization(cred, instance_id)
    end
  end

  def resolve(_, _), do: {:error, :invalid_ref}

  @doc "Returns true if the string is a credential reference."
  @spec ref?(String.t()) :: boolean()
  def ref?(@ref_prefix <> _uuid), do: true
  def ref?(_), do: false

  @doc "Deletes all credentials owned by a resource. Call when the resource is deleted."
  @spec delete_for_resource(String.t(), binary()) :: {non_neg_integer(), nil}
  def delete_for_resource(resource_type, resource_id) do
    from(c in Credential,
      where: c.resource_type == ^resource_type and c.resource_id == ^resource_id
    )
    |> Repo.delete_all()
  end

  @doc """
  Updates `access_mode` and `authorized_instance_ids` for all credentials
  owned by a resource.

  Call after the owning resource's access control changes (e.g. an identity
  profile's access_mode or authorized_instance_ids is updated) to keep
  credential authorization in sync with profile authorization.
  """
  @spec update_authorization_for_resource(String.t(), binary(), [binary()], atom()) ::
          {non_neg_integer(), nil}
  def update_authorization_for_resource(
        resource_type,
        resource_id,
        authorized_instance_ids,
        access_mode
      ) do
    from(c in Credential,
      where: c.resource_type == ^resource_type and c.resource_id == ^resource_id
    )
    |> Repo.update_all(
      set: [authorized_instance_ids: authorized_instance_ids, access_mode: access_mode]
    )
  end

  @doc "Deletes expired credentials. Safe to run periodically."
  @spec purge_expired() :: {non_neg_integer(), nil}
  def purge_expired do
    now = DateTime.utc_now(:second)

    from(c in Credential, where: not is_nil(c.expires_at) and c.expires_at < ^now)
    |> Repo.delete_all()
  end

  # ── Private helpers ──────────────────────────────────────────────────────────

  defp validate_uuid(id) do
    case Ecto.UUID.cast(id) do
      {:ok, _} -> {:ok, id}
      :error -> {:error, :invalid_ref}
    end
  end

  defp fetch_unexpired(id) do
    case Repo.get(Credential, id) do
      nil ->
        {:error, :not_found}

      %{expires_at: exp} = cred ->
        if is_nil(exp) or DateTime.compare(exp, DateTime.utc_now(:second)) == :gt do
          {:ok, cred}
        else
          {:error, :expired}
        end
    end
  end

  defp check_authorization(%{access_mode: :shared} = cred, _instance_id) do
    extract_value(cred)
  end

  defp check_authorization(%{access_mode: :restricted, authorized_instance_ids: []}, _instance_id) do
    {:error, :unauthorized}
  end

  defp check_authorization(
         %{access_mode: :restricted, authorized_instance_ids: ids} = cred,
         instance_id
       ) do
    if instance_id in ids, do: extract_value(cred), else: {:error, :unauthorized}
  end

  defp extract_value(cred) do
    case get_in(cred.value, ["v"]) do
      nil -> {:error, :not_found}
      value -> {:ok, value}
    end
  end
end
