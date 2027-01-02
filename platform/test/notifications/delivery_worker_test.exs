defmodule Contexla.Platform.Notifications.DeliveryWorkerTest do
  use Contexla.Platform.Test.Support.DataCase, async: true

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Platform.Delivery.Record, as: Delivery
  alias Contexla.Platform.Delivery.SendWorker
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
    test "new legacy calls stage durable intent and a queued old job imports once", %{
      ctx: ctx,
      group: group
    } do
      {:ok, nil, recipient} =
        Notifications.add_recipient(ctx, group.id, %{
          "channel" => "email",
          "address" => "legacy@example.com"
        })

      assert :ok =
               Notifications.notify(group.id, "Legacy subject", "Legacy body", %{fixture: true})

      alias Contexla.Platform.Notifications.Event
      assert [%Event{kind: :legacy, status: :pending, content: nil} = accepted] = Repo.all(Event)

      assert {:ok, %{event: %{content: nil, legacy_payload: nil}}} =
               Notifications.get_history(ctx, accepted.id)

      assert %{rows: [[ciphertext]]} =
               Repo.query!(
                 "SELECT legacy_payload FROM notification_events WHERE id = $1",
                 [Ecto.UUID.dump!(accepted.id)]
               )

      refute String.contains?(ciphertext, "Legacy body")
      refute Repo.exists?(Oban.Job)

      old_job =
        DeliveryWorker.new(%{
          "recipient_id" => recipient.id,
          "subject" => "Old subject",
          "body" => "Old body",
          "metadata" => %{}
        })
        |> Contexla.Platform.Execution.Queue.enqueue()

      assert {:ok, job} = old_job
      assert :ok = DeliveryWorker.perform(%{job | attempt: 1})
      assert :ok = DeliveryWorker.perform(%{job | attempt: 2})

      assert %Event{status: :pending, source_snapshot: %{"destination_revision" => "email"}} =
               Repo.get_by!(Event, occurrence_key: "legacy-delivery/#{job.id}")

      assert Repo.aggregate(Event, :count) == 2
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

      alias Contexla.Platform.Notifications.{
        Configuration,
        Decisions,
        Event
      }

      assert :ok = Notifications.notify(group.id, "Test", "Body", %{})
      assert {:ok, _} = Decisions.process(Repo.one!(Event).id, Configuration.database_now())
      delivery = Repo.one!(Delivery)

      assert :ok =
               SendWorker.perform(%Oban.Job{args: %{"delivery_id" => delivery.id, "cycle" => 1}})

      assert %Delivery{status: :failed, last_reason: "invalid_credentials"} =
               Repo.get!(Delivery, delivery.id)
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
