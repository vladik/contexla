defmodule Contexla.Platform.Notifications.DeliveryWorkerTest do
  use Contexla.Platform.Test.Support.DataCase, async: true

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Platform.{Secrets}
  alias Contexla.Platform.Notifications
  alias Contexla.Platform.Notifications.{DeliveryWorker, Recipients}

  setup do
    admin = admin_fixture()
    ctx = user_context_fixture(admin)

    {:ok, group} =
      Notifications.create_group(ctx, %{"name" => "test-group-#{System.unique_integer()}"})

    %{ctx: ctx, group: group}
  end

  describe "resolve_signing_secret" do
    test "legacy dispatch still enqueues its original job shape", %{ctx: ctx, group: group} do
      {:ok, nil, recipient} =
        Notifications.add_recipient(ctx, group.id, %{
          "channel" => "email",
          "address" => "legacy@example.com"
        })

      assert :ok =
               Notifications.notify(group.id, "Legacy subject", "Legacy body", %{fixture: true})

      recipient_id = recipient.id

      assert %Oban.Job{
               args: %{
                 "recipient_id" => ^recipient_id,
                 "subject" => "Legacy subject",
                 "body" => "Legacy body",
                 "metadata" => %{"fixture" => true}
               }
             } =
               Repo.one(
                 from j in Oban.Job,
                   where:
                     j.worker == "Contexla.Platform.Notifications.DeliveryWorker" and
                       fragment("?->>'recipient_id'", j.args) == ^recipient_id
               )
    end

    test "delivers without signing when no secret assigned", %{ctx: ctx, group: group} do
      {:ok, nil, recipient} =
        Notifications.add_recipient(ctx, group.id, %{
          "channel" => "email",
          "address" => "test@example.com"
        })

      # No signing_secret usage for email recipients
      assert {:error, :not_found} =
               Secrets.resolve_for_use("notification_recipient", recipient.id, "signing_secret")
    end

    test "webhook_url recipient gets signing secret in Secrets domain", %{ctx: ctx, group: group} do
      {:ok, raw_secret, recipient} =
        Notifications.add_recipient(ctx, group.id, %{
          "channel" => "webhook_url",
          "address" => "https://example.com/hook"
        })

      assert is_binary(raw_secret)
      assert String.length(raw_secret) == 64

      {:ok, payload, version} =
        Secrets.resolve_for_use("notification_recipient", recipient.id, "signing_secret")

      assert payload["secret"] == raw_secret
      assert version == 1
    end

    test "signing_secret is not a field on the Recipient struct", %{ctx: ctx, group: group} do
      {:ok, _raw_secret, recipient} =
        Notifications.add_recipient(ctx, group.id, %{
          "channel" => "webhook_url",
          "address" => "https://example.com/hook"
        })

      # signing_secret is not a schema field — the struct must not expose it at all
      loaded = Recipients.get_by_id(recipient.id)
      refute Map.has_key?(loaded, :signing_secret)
    end

    test "disabled signing secret blocks delivery", %{ctx: ctx, group: group} do
      {:ok, _raw_secret, recipient} =
        Notifications.add_recipient(ctx, group.id, %{
          "channel" => "webhook_url",
          "address" => "https://example.com/hook"
        })

      # Find and disable the secret
      {:ok, usage} =
        Secrets.get_usage_for_slot("notification_recipient", recipient.id, "signing_secret")

      :ok = Secrets.disable(ctx, usage.secret_id)

      # DeliveryWorker should return a credential resolution error (fail-closed)
      args = %{
        "recipient_id" => recipient.id,
        "subject" => "Test",
        "body" => "Body",
        "metadata" => %{}
      }

      job = %Oban.Job{args: args}
      result = DeliveryWorker.perform(job)
      assert {:error, {:credential_resolution_failed, :disabled}} = result
    end

    test "remove_recipient cleans up Secrets usage", %{ctx: ctx, group: group} do
      {:ok, _raw_secret, recipient} =
        Notifications.add_recipient(ctx, group.id, %{
          "channel" => "webhook_url",
          "address" => "https://example.com/hook"
        })

      {:ok, usage} =
        Secrets.get_usage_for_slot("notification_recipient", recipient.id, "signing_secret")

      assert usage.resource_id == recipient.id

      Notifications.remove_recipient(ctx, recipient.id, group.id)

      assert {:error, :not_found} =
               Secrets.get_usage_for_slot(
                 "notification_recipient",
                 recipient.id,
                 "signing_secret"
               )
    end
  end
end
