defmodule Contexla.Platform.Repo.Migrations.MigrateBrowsingCredentials do
  use Ecto.Migration

  import Ecto.Query

  alias Contexla.Platform.Repo
  alias Contexla.Platform.Browsing.Profiles.Identity
  alias Contexla.Platform.Credentials.Credential
  alias Contexla.Platform.Secrets.{Secret, Usage}

  def up do
    # Key must be loaded for EncryptedMap to function during Repo access
    Contexla.Platform.Secrets.EncryptionKey.ensure_loaded!()

    migrate_identity_credentials()
    drain_legacy_invocations()
  end

  def down do
    raise "Migration 20261227000001 is irreversible — secret UUIDs are not predictable"
  end

  # ── Credential migration ──────────────────────────────────────────────────────

  defp migrate_identity_credentials do
    identities = Repo.all(Identity)

    Enum.each(identities, fn identity ->
      config = identity.config || %{}
      bearer_ref = Map.get(config, "bearer_token_ref")
      basic_auth = Map.get(config, "basic_auth") || %{}
      password_ref = Map.get(basic_auth, "password_ref")

      cred_bearer =
        if is_binary(bearer_ref) && String.starts_with?(bearer_ref, "$secret:") do
          id = String.replace_prefix(bearer_ref, "$secret:", "")
          Repo.get(Credential, id)
        end

      cred_password =
        if is_binary(password_ref) && String.starts_with?(password_ref, "$secret:") do
          id = String.replace_prefix(password_ref, "$secret:", "")
          Repo.get(Credential, id)
        end

      new_config =
        config
        |> maybe_migrate_bearer(identity, cred_bearer)
        |> maybe_migrate_basic(identity, basic_auth, cred_password)

      if new_config != config do
        identity
        |> Ecto.Changeset.change(config: new_config)
        |> Repo.update!()
      end
    end)
  end

  defp maybe_migrate_bearer(config, _identity, nil), do: config

  defp maybe_migrate_bearer(config, identity, cred) do
    # cred.value is auto-decrypted by EncryptedMap: %{"v" => actual_token}
    actual_token = Map.get(cred.value, "v")

    if is_binary(actual_token) && actual_token != "" do
      secret_name = "identity-#{identity.id}-bearer"
      payload = %{"auth_mode" => "bearer", "token" => actual_token}

      secret =
        %Secret{}
        |> Secret.create_changeset(%{name: secret_name, created_by_user_id: nil}, payload)
        |> Repo.insert!()

      %Usage{}
      |> Usage.changeset(%{
        secret_id: secret.id,
        resource_kind: "browsing_identity",
        resource_id: identity.id,
        slot: "authentication",
        created_by_user_id: nil
      })
      |> Repo.insert!()

      Repo.delete!(cred)

      config
      |> Map.delete("bearer_token_ref")
      |> Map.put("auth_mode", "bearer")
    else
      config
    end
  end

  defp maybe_migrate_basic(config, _identity, _basic_auth, nil), do: config

  defp maybe_migrate_basic(config, identity, basic_auth, cred) do
    actual_password = Map.get(cred.value, "v")
    username = Map.get(basic_auth, "username") || ""

    if is_binary(actual_password) && actual_password != "" do
      secret_name = "identity-#{identity.id}-basic"
      payload = %{"auth_mode" => "basic", "username" => username, "password" => actual_password}

      secret =
        %Secret{}
        |> Secret.create_changeset(%{name: secret_name, created_by_user_id: nil}, payload)
        |> Repo.insert!()

      %Usage{}
      |> Usage.changeset(%{
        secret_id: secret.id,
        resource_kind: "browsing_identity",
        resource_id: identity.id,
        slot: "authentication",
        created_by_user_id: nil
      })
      |> Repo.insert!()

      Repo.delete!(cred)

      clean_basic_auth =
        basic_auth
        |> Map.delete("password_ref")
        |> Map.delete("username")

      config
      |> then(fn c ->
        if map_size(clean_basic_auth) == 0,
          do: Map.delete(c, "basic_auth"),
          else: Map.put(c, "basic_auth", clean_basic_auth)
      end)
      |> Map.put("auth_mode", "basic")
    else
      config
    end
  end

  # ── Drain legacy invocations ──────────────────────────────────────────────────

  # Mark any pending invocations with $secret: refs in their input as failed.
  # These cannot be executed under the new security model.
  defp drain_legacy_invocations do
    execute("""
    UPDATE platform_tool_invocations
    SET status = 'failed',
        error = '{"reason":"incompatible_invocation_format","detail":"Contains legacy $secret: credential references. Re-submit the request."}',
        completed_at = NOW()
    WHERE status IN ('pending', 'running')
      AND input::text LIKE '%$secret:%'
    """)

    execute("""
    UPDATE oban_jobs
    SET state = 'cancelled',
        discarded_at = NOW()
    WHERE state IN ('available', 'retryable', 'scheduled')
      AND worker = 'Elixir.Contexla.Platform.Tools.DispatchWorker'
      AND args->>'invocation_id' IN (
        SELECT id::text FROM platform_tool_invocations
        WHERE status = 'failed'
          AND error->>'reason' = 'incompatible_invocation_format'
      )
    """)
  end
end
