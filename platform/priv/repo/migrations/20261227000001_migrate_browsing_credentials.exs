defmodule Contexla.Platform.Repo.Migrations.MigrateBrowsingCredentials do
  use Ecto.Migration

  import Ecto.Query

  require Logger

  alias Contexla.Platform.Repo
  alias Contexla.Platform.Browsing.Profiles.Identity
  alias Contexla.Platform.Secrets.Secret
  alias __MODULE__.MigrationUsage, as: Usage

  # Migration-local Usage schema: hardcodes resource_kind field so this migration
  # stays compatible with the original DB column even after the rename migration runs.
  defmodule MigrationUsage do
    @moduledoc false
    use Ecto.Schema
    import Ecto.Changeset

    @primary_key {:id, :binary_id, autogenerate: true}
    @foreign_key_type :binary_id

    schema "secret_usages" do
      field(:secret_id, :binary_id)
      field(:resource_kind, :string)
      field(:resource_id, :string)
      field(:slot, :string)
      timestamps(type: :utc_datetime, updated_at: false)
    end

    def changeset(usage, attrs) do
      usage
      |> cast(attrs, [:secret_id, :resource_kind, :resource_id, :slot])
      |> validate_required([:secret_id, :resource_kind, :resource_id, :slot])
      |> unique_constraint([:resource_kind, :resource_id, :slot])
    end
  end

  # Inline schema — avoids dependency on Credentials.Credential which is removed in Phase 5.
  defmodule LocalCredential do
    use Ecto.Schema

    @primary_key {:id, :binary_id, autogenerate: false}
    schema "platform_credentials" do
      field(:resource_type, :string)
      field(:resource_id, :binary_id)
      field(:key, :string)
      field(:value, Contexla.Platform.Secrets.EncryptedMap)
      field(:access_mode, Ecto.Enum, values: [:shared, :restricted])
      field(:authorized_instance_ids, {:array, :binary_id})
      field(:expires_at, :utc_datetime)
    end
  end

  def up do
    # Key must be loaded for EncryptedMap to function during Repo access
    Contexla.Platform.Secrets.EncryptionKey.ensure_loaded!()
    migrate_identity_credentials()
    drain_legacy_invocations()
  end

  def down do
    raise "Migration 20261227000001 is irreversible"
  end

  # ── Credential migration ──────────────────────────────────────────────────────

  defp migrate_identity_credentials do
    identities = Repo.all(Identity)
    now = DateTime.utc_now(:second)

    Enum.each(identities, fn identity ->
      config = identity.config || %{}

      creds =
        from(c in LocalCredential,
          where: c.resource_type == "identity_profile" and c.resource_id == ^identity.id,
          where: c.key in ["bearer_token", "basic_auth_password"]
        )
        |> Repo.all()
        |> Map.new(&{&1.key, &1})

      bearer_cred = Map.get(creds, "bearer_token")
      basic_cred = Map.get(creds, "basic_auth_password")

      # Determine what to migrate: check credential rows first, then legacy literals in config
      bearer_ref = Map.get(config, "bearer_token_ref")
      basic_auth = Map.get(config, "basic_auth") || %{}
      password_ref = Map.get(basic_auth, "password_ref")

      has_bearer_cred = not is_nil(bearer_cred)
      has_basic_cred = not is_nil(basic_cred)

      has_bearer_literal =
        is_binary(bearer_ref) and bearer_ref != "" and
          not String.starts_with?(bearer_ref, "$secret:")

      has_basic_literal =
        is_binary(password_ref) and password_ref != "" and
          not String.starts_with?(password_ref, "$secret:")

      cond do
        # Basic takes precedence — matches original runtime: basic_auth pattern matched first.
        has_basic_cred or has_basic_literal ->
          username = Map.get(basic_auth, "username") || ""

          if has_bearer_cred or has_bearer_literal do
            Logger.warning(
              "MigrateBrowsingCredentials: identity #{identity.id} has both bearer and basic — " <>
                "migrating basic only (matches runtime precedence)"
            )
          end

          value =
            if has_basic_cred do
              migrate_cred_row(identity, basic_cred, "basic", now, username: username)
            else
              migrate_literal(identity, password_ref, "basic", username: username)
            end

          case value do
            :ok ->
              clean_basic =
                basic_auth
                |> Map.delete("password_ref")
                |> Map.delete("username")

              clean_config =
                config
                |> then(fn c ->
                  if map_size(clean_basic) == 0,
                    do: Map.delete(c, "basic_auth"),
                    else: Map.put(c, "basic_auth", clean_basic)
                end)
                |> Map.put("auth_mode", "basic")

              identity
              |> Ecto.Changeset.change(config: clean_config)
              |> Repo.update!()

              if has_basic_cred, do: Repo.delete!(basic_cred)

            :skip ->
              # Credential was expired. Set auth_mode so the DispatchWorker returns
              # :secret_not_assigned instead of silently treating the profile as anonymous.
              clean_config = Map.put(config, "auth_mode", "basic")

              identity
              |> Ecto.Changeset.change(config: clean_config)
              |> Repo.update!()

              if has_basic_cred, do: Repo.delete!(basic_cred)
          end

        has_bearer_cred or has_bearer_literal ->
          value =
            if has_bearer_cred do
              migrate_cred_row(identity, bearer_cred, "bearer", now)
            else
              migrate_literal(identity, bearer_ref, "bearer")
            end

          case value do
            :ok ->
              clean_config =
                config
                |> Map.delete("bearer_token_ref")
                |> Map.put("auth_mode", "bearer")

              identity
              |> Ecto.Changeset.change(config: clean_config)
              |> Repo.update!()

              if has_bearer_cred, do: Repo.delete!(bearer_cred)

            :skip ->
              # Credential was expired. Set auth_mode so the DispatchWorker returns
              # :secret_not_assigned instead of silently treating the profile as anonymous.
              clean_config =
                config
                |> Map.delete("bearer_token_ref")
                |> Map.put("auth_mode", "bearer")

              identity
              |> Ecto.Changeset.change(config: clean_config)
              |> Repo.update!()

              if has_bearer_cred, do: Repo.delete!(bearer_cred)
          end

        true ->
          :ok
      end
    end)
  end

  defp migrate_cred_row(identity, cred, type, now, opts \\ []) do
    if not is_nil(cred.expires_at) and DateTime.compare(cred.expires_at, now) != :gt do
      Logger.warning(
        "MigrateBrowsingCredentials: skipping expired #{type} credential for identity #{identity.id}"
      )

      :skip
    else
      actual_value = Map.get(cred.value, "v")

      if is_binary(actual_value) and actual_value != "" do
        payload = build_payload(type, actual_value, opts)
        # Transfer future expires_at so the secret inherits the credential's expiry.
        secret_opts =
          if not is_nil(cred.expires_at), do: [expires_at: cred.expires_at], else: []

        create_secret_and_usage(identity, payload, secret_opts)

        # Reconcile authorization: apply the intersection of credential and profile restrictions
        reconcile_authorization(identity, cred)

        :ok
      else
        Logger.warning(
          "MigrateBrowsingCredentials: skipping #{type} credential for identity #{identity.id} — empty value"
        )

        :skip
      end
    end
  end

  defp migrate_literal(identity, value, type, opts \\ []) do
    if is_binary(value) and value != "" do
      payload = build_payload(type, value, opts)
      create_secret_and_usage(identity, payload)
      :ok
    else
      :skip
    end
  end

  defp build_payload("bearer", token, _opts),
    do: %{"auth_mode" => "bearer", "token" => token}

  defp build_payload("basic", password, opts),
    do: %{
      "auth_mode" => "basic",
      "username" => Keyword.get(opts, :username, ""),
      "password" => password
    }

  defp create_secret_and_usage(identity, payload, opts \\ []) do
    suffix = System.unique_integer([:positive, :monotonic])
    auth_type = Map.get(payload, "auth_mode")
    secret_name = "identity-#{identity.id}-#{auth_type}-#{suffix}"

    attrs = %{name: secret_name, created_by_user_id: nil}

    attrs =
      case Keyword.get(opts, :expires_at) do
        nil -> attrs
        expires_at -> Map.put(attrs, :expires_at, expires_at)
      end

    secret =
      %Secret{}
      |> Secret.create_changeset(attrs, payload)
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
  end

  # Compute the effective authorized_instance_ids as the intersection of credential and profile.
  # Handles the shared-profile case: when a profile is :shared (no restriction) but the
  # credential was :restricted, the credential's list becomes the governing restriction.
  defp reconcile_authorization(identity, cred) do
    cred_ids = cred.authorized_instance_ids || []

    case cred.access_mode do
      :shared ->
        # Credential is shared — profile's existing access control governs, nothing to tighten
        :ok

      :restricted ->
        # Credential imposed a restriction. When the profile is :shared, the credential's list
        # is the full restriction. When both are restricted, take the narrower intersection.
        effective_ids =
          if identity.access_mode == :shared do
            cred_ids
          else
            Enum.filter(identity.authorized_instance_ids || [], fn id -> id in cred_ids end)
          end

        needs_update =
          identity.access_mode != :restricted or
            Enum.sort(identity.authorized_instance_ids || []) != Enum.sort(effective_ids)

        if needs_update do
          Logger.warning(
            "MigrateBrowsingCredentials: tightening identity #{identity.id} " <>
              "to #{inspect(effective_ids)} (preserving credential restriction)"
          )

          identity
          |> Ecto.Changeset.change(
            access_mode: :restricted,
            authorized_instance_ids: effective_ids
          )
          |> Repo.update!()
        end
    end
  end

  # ── Drain legacy invocations ──────────────────────────────────────────────────

  defp drain_legacy_invocations do
    execute("""
    UPDATE tool_invocations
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
        SELECT id::text FROM tool_invocations
        WHERE status = 'failed'
          AND error->>'reason' = 'incompatible_invocation_format'
      )
    """)
  end
end
