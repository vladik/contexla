defmodule Contexla.Platform.Test.Notifications.ConfigurationTest do
  use Contexla.Platform.Test.Support.DataCase, async: true

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Applications.Sdk.{Instance, Runtime}
  alias Contexla.Platform.{Applications, AuditLog, Identity, Notifications, Scheduling}
  alias Contexla.Platform.Notifications.{Event, Group, Resource}
  alias Contexla.Platform.Test.Support.PackageFixtures.TestApplication

  @platform_source %{type: "platform.test", id: "notifications"}

  setup do
    admin = admin_fixture()
    ctx = user_context_fixture(admin)

    {:ok, group} = Notifications.create_group(ctx, %{"name" => "Operations"})

    %{admin: admin, ctx: ctx, group: group}
  end

  test "resolves Default, keeps overrides sparse, and enforces independent hard gates", %{
    ctx: ctx,
    group: group
  } do
    assert {:ok, %{effective: %{"delivery_enabled" => false, "max_delivery_attempts" => 3}}} =
             Notifications.platform_assignment(ctx, @platform_source)

    assert {:ok, assignment} =
             Notifications.put_platform_assignment(ctx, @platform_source, %{
               "group_id" => group.id
             })

    assert assignment.effective["delivery_enabled"]
    assert assignment.effective["event_types"] == []

    muted = DateTime.utc_now() |> DateTime.add(1, :hour) |> DateTime.to_iso8601()
    expired = DateTime.utc_now() |> DateTime.add(-1, :hour) |> DateTime.to_iso8601()

    assert {:ok, override} =
             Notifications.put_platform_assignment(ctx, @platform_source, %{
               "overrides" => %{"max_delivery_attempts" => 5, "muted_until" => muted}
             })

    assert override.overrides == %{"max_delivery_attempts" => 5, "muted_until" => muted}
    assert override.effective["max_delivery_attempts"] == 5
    refute override.effective["delivery_enabled"]

    assert {:ok, reset} =
             Notifications.put_platform_assignment(ctx, @platform_source, %{"overrides" => %{}})

    assert reset.effective["delivery_enabled"]
    assert reset.effective["max_delivery_attempts"] == 3
    assert reset.routing_revision == override.routing_revision

    assert {:ok, disabled} =
             Notifications.save_policy(ctx, nil, %{
               "name" => "Disabled",
               "settings" => %{"enabled" => false}
             })

    assert {:ok, result} =
             Notifications.put_platform_assignment(ctx, @platform_source, %{
               "policy_id" => disabled.id,
               "overrides" => %{"enabled" => true, "muted_until" => expired}
             })

    refute result.effective["delivery_enabled"]
    assert {:error, :policy_in_use} = Notifications.delete_policy(ctx, disabled.id)
    assert {:error, :default_policy} = Notifications.delete_policy(ctx, assignment.policy_id)

    assert {:ok, off} =
             Notifications.put_platform_assignment(ctx, @platform_source, %{"group_id" => nil})

    assert is_nil(off.group_id)
    assert off.routing_revision == reset.routing_revision + 1
    assert Enum.any?(AuditLog.list_recent(ctx, 20), &(&1.action == "notification_resource.saved"))
  end

  test "validates prospective settings and refuses forged config fields", %{
    ctx: ctx,
    group: group
  } do
    assert {:error, {:invalid_setting, "max_delivery_attempts"}} =
             Notifications.save_policy(ctx, nil, %{
               "name" => "Invalid",
               "settings" => %{"max_delivery_attempts" => 11}
             })

    assert {:error, :invalid_assignment} =
             Notifications.put_platform_assignment(ctx, @platform_source, %{
               "owner_key" => "forged"
             })

    assert {:error, :group_not_found} =
             Notifications.put_platform_assignment(ctx, @platform_source, %{
               "group_id" => Ecto.UUID.generate()
             })

    assert {:error, :reminders_unsupported} =
             Notifications.put_platform_assignment(ctx, @platform_source, %{
               "group_id" => group.id,
               "overrides" => %{"reminders_enabled" => true}
             })

    assert {:error, :unsupported_event_type} =
             Notifications.put_platform_assignment(ctx, @platform_source, %{
               "group_id" => group.id,
               "overrides" => %{"event_types" => ["unknown.event"]}
             })

    refute Repo.exists?(Resource)

    assert {:ok, policy} = Notifications.save_policy(ctx, nil, %{"name" => "Selectable"})

    assert {:ok, _} =
             Notifications.put_platform_assignment(ctx, @platform_source, %{
               "policy_id" => policy.id
             })

    assert {:error, :reminders_unsupported} =
             Notifications.save_policy(ctx, policy.id, %{
               "settings" => %{"reminders_enabled" => true}
             })
  end

  test "rejects stale administrator contexts, unsafe URLs and untrusted recipient IDs",
       %{admin: admin, ctx: ctx, group: group} do
    for url <- [
          "plain text",
          "ftp://example.com/a",
          "https://user@example.com/a",
          "https://example.com/a#fragment",
          "http://[::1]:65536/"
        ] do
      assert {:error, :invalid_webhook_url} =
               Notifications.add_recipient(ctx, group.id, %{
                 "channel" => "webhook_url",
                 "address" => url
               })
    end

    assert [] = Notifications.list_recipients(ctx, group.id)
    assert Repo.get!(Group, group.id).membership_revision == group.membership_revision

    assert {:ok, _, recipient} =
             Notifications.add_recipient(ctx, group.id, %{
               "channel" => "webhook_url",
               "address" => "http://127.0.0.1:8080/receiver"
             })

    assert Repo.get!(Group, group.id).membership_revision == group.membership_revision + 1

    assert {:error, :not_found} = Notifications.remove_recipient(ctx, "malformed", group.id)
    assert {:ok, _} = Identity.update_user_role(admin, :operator)

    assert {:error, :unauthorized} = Notifications.delete_group(ctx, group)
    assert {:error, :unauthorized} = Notifications.remove_recipient(ctx, recipient.id, group.id)
    assert [] = Notifications.list_recipients(ctx, group.id)
    assert {:error, :unauthorized} = Notifications.save_policy(ctx, nil, %{"name" => "Forbidden"})

    assert {:error, :source_not_found} =
             Notifications.put_platform_assignment(ctx, @platform_source, %{"group_id" => nil})
  end

  test "keeps live legacy schedule configuration authoritative", %{ctx: ctx, group: group} do
    instance = create_instance(ctx)

    assert {:ok, schedule} =
             Scheduling.create_operation(ctx, instance.id, %{
               operation_id: "test.echo",
               cron_expression: "* * * * *",
               notification_group_id: group.id
             })

    source = %{type: "platform.schedule", id: schedule.id}

    assert {:ok, %{authority: :legacy, group_id: group_id}} =
             Notifications.platform_assignment(ctx, source)

    assert group_id == group.id

    assert {:error, :legacy_assignment} =
             Notifications.put_platform_assignment(ctx, source, %{"group_id" => nil})

    assert {:ok, _} =
             Scheduling.update_operation(ctx, schedule.id, instance.id, %{
               notification_group_id: nil
             })

    assert {:ok, %{group_id: nil, effective: %{"delivery_enabled" => false}}} =
             Notifications.platform_assignment(ctx, source)
  end

  test "checks owning package and current actor, with no intake before cutover",
       %{ctx: ctx, group: group} do
    operator = user_fixture()
    first = create_instance(ctx)
    second = create_instance(ctx)
    supplied = sdk_instance(first, operator.id)
    source = %{type: "test.resource", id: first.id}

    assert {:ok, _} =
             Runtime.put_notification_assignment(supplied, source, %{"group_id" => group.id})

    assert {:error, :source_not_found} =
             Runtime.notification_assignment(supplied, %{source | id: second.id})

    assert {:error, :source_not_found} =
             Runtime.notification_assignment(%{supplied | application_version: "0.0.0"}, source)

    assert {:error, :notifications_not_active} =
             Runtime.publish_notification_event(supplied, source, %{
               id: "run-1",
               type: "test.completed",
               outcome: :success,
               classification: :ordinary,
               occurred_at: DateTime.utc_now(),
               content: %{subject: "Completed", body: "Result persisted."}
             })

    assert {:error, :notifications_not_active} =
             Runtime.report_notification_condition(%{supplied | actor_id: nil}, source, %{
               id: "report-1",
               key: "availability",
               order: 1,
               status: :invalidated,
               observed_at: DateTime.utc_now(),
               reason: "source_removed"
             })

    refute Repo.exists?(Event)

    assert {:ok, :inactive} =
             Runtime.deactivate_notification_resource(%{supplied | actor_id: nil}, source)

    assert {:ok, %{effective: %{"delivery_enabled" => false}}} =
             Runtime.notification_assignment(supplied, source)

    assert {:ok, _} = Identity.deactivate_user(operator)
    assert {:error, :unauthenticated} = Runtime.notification_assignment(supplied, source)
  end

  test "reactivation is explicit and preserves settings while retirement is final", %{
    ctx: ctx,
    group: group
  } do
    instance = create_instance(ctx)
    producer = sdk_instance(instance, ctx.user.id)
    source = %{type: "test.resource", id: instance.id}

    assert {:ok, configured} =
             Runtime.put_notification_assignment(producer, source, %{
               "group_id" => group.id,
               "overrides" => %{"max_delivery_attempts" => 4}
             })

    assert {:ok, :inactive} = Runtime.deactivate_notification_resource(producer, source)

    assert {:error, :unauthenticated} =
             Runtime.reactivate_notification_resource(%{producer | actor_id: nil}, source)

    assert {:error, :resource_inactive} =
             Runtime.put_notification_assignment(producer, source, %{})

    assert {:ok, %{status: :inactive}} = Runtime.notification_assignment(producer, source)
    assert {:ok, :active} = Runtime.reactivate_notification_resource(producer, source)
    assert {:ok, active} = Runtime.notification_assignment(producer, source)
    assert active.id == configured.id
    assert active.group_id == group.id
    assert active.policy_id == configured.policy_id
    assert active.overrides == configured.overrides
    assert active.routing_revision == configured.routing_revision + 2
    assert DateTime.after?(active.activated_at, configured.activated_at)
    assert {:ok, :retired} = Runtime.retire_notification_resource(producer, source)

    assert {:error, :resource_retired} =
             Runtime.reactivate_notification_resource(producer, source)
  end

  test "Group deletion advances routing with audit and permits explicit reassignment", %{
    ctx: ctx,
    group: group
  } do
    assert {:ok, first} =
             Notifications.put_platform_assignment(ctx, @platform_source, %{
               "group_id" => group.id
             })

    {:ok, replacement} = Notifications.create_group(ctx, %{"name" => "Replacement"})
    instance = create_instance(ctx)
    source = %{type: "test.resource", id: instance.id}
    producer = sdk_instance(instance, ctx.user.id)

    assert {:ok, other} =
             Runtime.put_notification_assignment(producer, source, %{"group_id" => replacement.id})

    assert {:ok, _} = Notifications.delete_group(ctx, group)
    assert {:ok, detached} = Notifications.platform_assignment(ctx, @platform_source)
    assert detached.group_id == nil
    assert detached.revision == first.revision + 1
    assert detached.routing_revision == first.routing_revision + 1
    assert DateTime.after?(detached.routing_changed_at, first.routing_changed_at)
    assert {:ok, ^other} = Runtime.notification_assignment(producer, source)

    assert Enum.any?(
             AuditLog.list_recent(ctx, 20),
             &(&1.action == "notification_resource.group_removed")
           )

    assert {:ok, restored} =
             Notifications.put_platform_assignment(ctx, @platform_source, %{
               "group_id" => replacement.id
             })

    assert restored.routing_revision == detached.routing_revision + 1
    refute Repo.exists?(Event)
  end

  test "reports match declared classifications and unsafe IDs never reach persistence", %{
    ctx: ctx
  } do
    instance = create_instance(ctx)
    producer = sdk_instance(instance, ctx.user.id)
    source = %{type: "test.resource", id: instance.id}

    event = %{
      id: "check-1",
      type: "test.check",
      outcome: :success,
      classification: :ordinary,
      occurred_at: DateTime.utc_now(),
      content: %{subject: "Completed", body: "First line\nSecond line"}
    }

    assert {:error, :event_classification_mismatch} =
             Runtime.publish_notification_event(producer, source, event)

    assert {:error, :invalid_notification_event} =
             Runtime.publish_notification_event(producer, source, %{event | id: <<0>>})

    assert {:error, :source_not_found} =
             Runtime.notification_assignment(producer, %{source | id: <<0>>})
  end

  defp create_instance(context) do
    {:ok, instance} =
      Applications.create_instance(context, %{
        "application_id" => TestApplication.definition().id,
        "name" => "Notification Fixture #{Ecto.UUID.generate()}"
      })

    instance
  end

  defp sdk_instance(instance, actor_id) do
    %Instance{
      id: instance.id,
      application_id: instance.application_id,
      application_version: instance.application_version,
      name: instance.name,
      config: instance.config,
      actor_id: actor_id
    }
  end
end
