defmodule Contexla.Platform.Credentials do
  @moduledoc """
  Generic platform credential store.

  Provides encrypted storage for secrets (API tokens, passwords, signing keys)
  that must not appear in plaintext in application configs or tool invocation
  inputs. Callers receive an opaque reference string in the form
  `"$secret:<uuid>"`. That reference is what gets stored in configs and tool
  inputs; the DispatchWorker resolves it at execution time.

  ## Reference convention

  Any string value starting with "$secret:" is a credential reference. The
  DispatchWorker recursively scans tool invocation inputs and replaces all such
  references with their actual values immediately before execution. The resolved
  values exist only in memory for the duration of the tool call.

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
  """
  @spec store(String.t(), binary() | nil, String.t(), String.t()) ::
          {:ok, String.t()} | {:error, term()}
  def store(resource_type, resource_id \\ nil, key, value) when is_binary(value) do
    attrs = %{
      resource_type: resource_type,
      resource_id: resource_id,
      key: key,
      value: %{"v" => value}
    }

    case %Credential{} |> Credential.changeset(attrs) |> Repo.insert() do
      {:ok, cred} -> {:ok, @ref_prefix <> cred.id}
      {:error, _} = err -> err
    end
  end

  @doc """
  Resolves a `"$secret:<uuid>"` reference to its actual value.

  Returns `{:error, :not_found}` for unknown refs and `{:error, :expired}` for
  entries past their `expires_at` timestamp.

  Non-reference strings (not starting with `"$secret:"`) return
  `{:error, :invalid_ref}` — the caller is responsible for distinguishing
  literal values from references before calling this function.
  """
  @spec resolve(String.t()) :: {:ok, String.t()} | {:error, :not_found | :expired | :invalid_ref}
  def resolve(@ref_prefix <> id) do
    now = DateTime.utc_now(:second)

    case Repo.get(Credential, id) do
      nil ->
        {:error, :not_found}

      %{expires_at: exp} when not is_nil(exp) and exp < now ->
        {:error, :expired}

      cred ->
        case get_in(cred.value, ["v"]) do
          nil -> {:error, :not_found}
          value -> {:ok, value}
        end
    end
  end

  def resolve(_), do: {:error, :invalid_ref}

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

  @doc "Deletes expired credentials. Safe to run periodically."
  @spec purge_expired() :: {non_neg_integer(), nil}
  def purge_expired do
    now = DateTime.utc_now(:second)
    from(c in Credential, where: not is_nil(c.expires_at) and c.expires_at < ^now) |> Repo.delete_all()
  end
end
