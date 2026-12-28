defmodule Contexla.Platform.Repo.Migrations.MigrateNotificationSigningSecrets do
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

  defmodule MigrationRecipient do
    @moduledoc false
    use Ecto.Schema
    @primary_key {:id, :binary_id, autogenerate: false}
    schema "notification_recipients" do
      field(:signing_secret, Contexla.Platform.Secrets.EncryptedMap)
    end
  end

  def up do
    Contexla.Platform.Secrets.EncryptionKey.ensure_loaded!()
    migrate_signing_secrets()
  end

  def down do
    raise "Migration 20261228000001 is irreversible"
  end

  defp migrate_signing_secrets do
    recipients = Repo.all(MigrationRecipient)

    {ok_count, failed_ids} =
      Enum.reduce(recipients, {0, []}, fn recipient, {ok, failed} ->
        case recipient.signing_secret do
          nil ->
            {ok + 1, failed}

          %{} = signing_secret ->
            if slot_exists?("notification_recipient", recipient.id, "signing_secret") do
              {ok + 1, failed}
            else
              case migrate_one(recipient.id, signing_secret) do
                :ok ->
                  {ok + 1, failed}

                {:error, reason} ->
                  Logger.error(
                    "MigrateNotificationSigningSecrets: failed for #{recipient.id}: #{inspect(reason)}"
                  )

                  {ok, [recipient.id | failed]}
              end
            end
        end
      end)

    if failed_ids != [] do
      Logger.error(
        "MigrateNotificationSigningSecrets: #{length(failed_ids)} recipients could not be migrated: " <>
          Enum.join(failed_ids, ", ") <>
          ". These recipients will deliver unsigned webhooks. " <>
          "Re-run the migration or reassign signing secrets manually."
      )
    end

    Logger.info(
      "MigrateNotificationSigningSecrets: migrated #{ok_count} recipients, #{length(failed_ids)} failed"
    )
  end

  defp migrate_one(recipient_id, signing_secret) do
    suffix = System.unique_integer([:positive, :monotonic])
    secret_name = "notif-recipient-#{recipient_id}-signing-#{suffix}"

    result =
      Repo.transaction(fn ->
        secret =
          case %Secret{}
               |> Secret.create_changeset(
                 %{name: secret_name, created_by_user_id: nil},
                 signing_secret
               )
               |> Repo.insert() do
            {:ok, s} -> s
            {:error, cs} -> Repo.rollback(cs)
          end

        case %Usage{}
             |> Usage.changeset(%{
               secret_id: secret.id,
               resource_kind: "notification_recipient",
               resource_id: recipient_id,
               slot: "signing_secret",
               created_by_user_id: nil
             })
             |> Repo.insert() do
          {:ok, _} -> :ok
          {:error, cs} -> Repo.rollback(cs)
        end
      end)

    case result do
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
