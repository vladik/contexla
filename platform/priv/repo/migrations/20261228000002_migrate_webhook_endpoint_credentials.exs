defmodule Contexla.Platform.Repo.Migrations.MigrateWebhookEndpointCredentials do
  use Ecto.Migration

  import Ecto.Query

  require Logger

  alias Contexla.Platform.Repo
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

  defmodule MigrationEndpoint do
    @moduledoc false
    use Ecto.Schema
    @primary_key {:id, :binary_id, autogenerate: false}
    schema "webhook_endpoints" do
      field(:url, :string)
      field(:signing_secret, Contexla.Platform.Secrets.EncryptedMap)
    end
  end

  defmodule MigrationRecipient do
    @moduledoc false
    use Ecto.Schema
    @primary_key {:id, :binary_id, autogenerate: false}
    schema "notification_recipients" do
      field(:channel, :string)
      field(:address, :string)
      field(:signing_secret, Contexla.Platform.Secrets.EncryptedMap)
    end
  end

  def up do
    Contexla.Platform.Secrets.EncryptionKey.ensure_loaded!()
    migrate_endpoint_signing_secrets()
    migrate_endpoint_urls()
    migrate_recipient_addresses()
    create_signing_sentinels_for_failed_recipients()
  end

  def down do
    raise "Migration 20261228000002 is irreversible"
  end

  # -- Webhook endpoints: signing secrets -----------------------------------------

  defp migrate_endpoint_signing_secrets do
    endpoints = Repo.all(MigrationEndpoint)

    {ok_count, failed_ids} =
      Enum.reduce(endpoints, {0, []}, fn endpoint, {ok, failed} ->
        if is_nil(endpoint.signing_secret) or
             slot_exists?("webhook_endpoint", endpoint.id, "signing_secret") do
          {ok + 1, failed}
        else
          case migrate_endpoint_signing(endpoint) do
            :ok ->
              {ok + 1, failed}

            {:error, reason} ->
              Logger.error(
                "MigrateWebhookEndpointCredentials: signing failed for endpoint #{endpoint.id}: #{inspect(reason)}"
              )

              _ =
                create_disabled_sentinel(
                  "webhook-endpoint-#{endpoint.id}-signing-disabled",
                  "webhook_endpoint",
                  endpoint.id,
                  "signing_secret"
                )

              {ok, [endpoint.id | failed]}
          end
        end
      end)

    Logger.info(
      "MigrateWebhookEndpointCredentials: migrated #{ok_count} endpoint signing secrets, #{length(failed_ids)} failed (sentinels created)"
    )
  end

  defp migrate_endpoint_signing(endpoint) do
    suffix = System.unique_integer([:positive, :monotonic])
    secret_name = "webhook-endpoint-#{endpoint.id}-signing-#{suffix}"

    Repo.transaction(fn ->
      secret =
        case %Secret{}
             |> Secret.create_changeset(
               %{name: secret_name, created_by_user_id: nil},
               endpoint.signing_secret
             )
             |> Repo.insert() do
          {:ok, s} -> s
          {:error, cs} -> Repo.rollback(cs)
        end

      case %Usage{}
           |> Usage.changeset(%{
             secret_id: secret.id,
             resource_kind: "webhook_endpoint",
             resource_id: endpoint.id,
             slot: "signing_secret",
             created_by_user_id: nil
           })
           |> Repo.insert() do
        {:ok, _} -> :ok
        {:error, cs} -> Repo.rollback(cs)
      end
    end)
    |> case do
      {:ok, :ok} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  # -- Webhook endpoints: URLs ----------------------------------------------------

  defp migrate_endpoint_urls do
    endpoints = Repo.all(MigrationEndpoint)

    {ok_count, skipped} =
      Enum.reduce(endpoints, {0, 0}, fn endpoint, {ok, skip} ->
        url = endpoint.url

        if is_nil(url) or url == "" or slot_exists?("webhook_endpoint", endpoint.id, "url") do
          {ok, skip + 1}
        else
          case migrate_endpoint_url(endpoint, url) do
            :ok ->
              {ok + 1, skip}

            {:error, reason} ->
              Logger.error(
                "MigrateWebhookEndpointCredentials: url migration failed for endpoint #{endpoint.id}: #{inspect(reason)}"
              )

              {ok, skip + 1}
          end
        end
      end)

    Logger.info(
      "MigrateWebhookEndpointCredentials: migrated #{ok_count} endpoint URLs, #{skipped} skipped"
    )
  end

  defp migrate_endpoint_url(endpoint, url) do
    suffix = System.unique_integer([:positive, :monotonic])
    secret_name = "webhook-endpoint-#{endpoint.id}-url-#{suffix}"

    Repo.transaction(fn ->
      secret =
        case %Secret{}
             |> Secret.create_changeset(%{name: secret_name, created_by_user_id: nil}, %{
               "url" => url
             })
             |> Repo.insert() do
          {:ok, s} -> s
          {:error, cs} -> Repo.rollback(cs)
        end

      case %Usage{}
           |> Usage.changeset(%{
             secret_id: secret.id,
             resource_kind: "webhook_endpoint",
             resource_id: endpoint.id,
             slot: "url",
             created_by_user_id: nil
           })
           |> Repo.insert() do
        {:ok, _} -> :ok
        {:error, cs} -> Repo.rollback(cs)
      end
    end)
    |> case do
      {:ok, :ok} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  # -- Notification recipients: webhook_url addresses ----------------------------

  defp migrate_recipient_addresses do
    recipients =
      Repo.all(from(r in MigrationRecipient, where: r.channel == "webhook_url"))

    {ok_count, skipped} =
      Enum.reduce(recipients, {0, 0}, fn recipient, {ok, skip} ->
        address = recipient.address

        if is_nil(address) or address == "" or
             slot_exists?("notification_recipient", recipient.id, "address") do
          {ok, skip + 1}
        else
          case migrate_recipient_address(recipient, address) do
            :ok ->
              {ok + 1, skip}

            {:error, reason} ->
              Logger.error(
                "MigrateWebhookEndpointCredentials: address migration failed for recipient #{recipient.id}: #{inspect(reason)}"
              )

              {ok, skip + 1}
          end
        end
      end)

    Logger.info(
      "MigrateWebhookEndpointCredentials: migrated #{ok_count} recipient addresses, #{skipped} skipped"
    )
  end

  defp migrate_recipient_address(recipient, address) do
    suffix = System.unique_integer([:positive, :monotonic])
    secret_name = "notif-recipient-#{recipient.id}-address-#{suffix}"

    Repo.transaction(fn ->
      secret =
        case %Secret{}
             |> Secret.create_changeset(%{name: secret_name, created_by_user_id: nil}, %{
               "url" => address
             })
             |> Repo.insert() do
          {:ok, s} -> s
          {:error, cs} -> Repo.rollback(cs)
        end

      case %Usage{}
           |> Usage.changeset(%{
             secret_id: secret.id,
             resource_kind: "notification_recipient",
             resource_id: recipient.id,
             slot: "address",
             created_by_user_id: nil
           })
           |> Repo.insert() do
        {:ok, _} -> :ok
        {:error, cs} -> Repo.rollback(cs)
      end
    end)
    |> case do
      {:ok, :ok} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  # -- Disabled sentinels for recipients that failed 20261228000001 ---------------

  defp create_signing_sentinels_for_failed_recipients do
    # Find webhook_url recipients with signing_secret column but no Secrets entry.
    # These failed migration 20261228000001; create a disabled sentinel so delivery
    # fails closed rather than delivering unsigned.
    recipients =
      Repo.all(from(r in MigrationRecipient, where: r.channel == "webhook_url"))

    sentinel_count =
      Enum.count(recipients, fn recipient ->
        needs_sentinel?(recipient)
      end)

    Enum.each(recipients, fn recipient ->
      if needs_sentinel?(recipient) do
        result =
          create_disabled_sentinel(
            "notif-recipient-#{recipient.id}-signing-disabled",
            "notification_recipient",
            recipient.id,
            "signing_secret"
          )

        case result do
          :ok ->
            Logger.warning(
              "MigrateWebhookEndpointCredentials: created disabled sentinel for recipient #{recipient.id} (migration 20261228000001 had failed)"
            )

          {:error, reason} ->
            Logger.error(
              "MigrateWebhookEndpointCredentials: could not create sentinel for recipient #{recipient.id}: #{inspect(reason)}"
            )
        end
      end
    end)

    if sentinel_count > 0 do
      Logger.warning(
        "MigrateWebhookEndpointCredentials: #{sentinel_count} webhook_url recipients had no signing Secret — disabled sentinels created; delivery for these recipients will fail until signing secrets are reassigned manually"
      )
    end
  end

  defp needs_sentinel?(recipient) do
    not is_nil(recipient.signing_secret) and
      not slot_exists?("notification_recipient", recipient.id, "signing_secret")
  end

  # -- Helpers -------------------------------------------------------------------

  defp create_disabled_sentinel(name, resource_kind, resource_id, slot) do
    suffix = System.unique_integer([:positive, :monotonic])
    unique_name = "#{name}-#{suffix}"

    Repo.transaction(fn ->
      secret =
        case %Secret{}
             |> Secret.create_changeset(%{name: unique_name, created_by_user_id: nil}, %{
               "disabled_sentinel" => true
             })
             |> Ecto.Changeset.put_change(:disabled_at, DateTime.utc_now(:second))
             |> Repo.insert() do
          {:ok, s} -> s
          {:error, cs} -> Repo.rollback(cs)
        end

      case %Usage{}
           |> Usage.changeset(%{
             secret_id: secret.id,
             resource_kind: resource_kind,
             resource_id: resource_id,
             slot: slot,
             created_by_user_id: nil
           })
           |> Repo.insert() do
        {:ok, _} -> :ok
        {:error, cs} -> Repo.rollback(cs)
      end
    end)
    |> case do
      {:ok, :ok} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp slot_exists?(resource_kind, resource_id, slot) do
    Repo.exists?(
      from(u in Usage,
        where:
          u.resource_kind == ^resource_kind and
            u.resource_id == ^resource_id and
            u.slot == ^slot
      )
    )
  end
end
