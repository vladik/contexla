defmodule Contexla.Applications.Sdk.Test.NotificationTest do
  use ExUnit.Case, async: false

  alias Contexla.Applications.Sdk.{Notification, Runtime}

  defmodule ExistingHost do
    def notify(_group, _subject, _body, _metadata), do: :ok
  end

  test "preserves legacy notify without requiring new host callbacks" do
    app = :contexla_application_sdk
    previous = Application.get_env(app, :services)
    Application.put_env(app, :services, %{platform: ExistingHost})

    on_exit(fn ->
      if previous,
        do: Application.put_env(app, :services, previous),
        else: Application.delete_env(app, :services)
    end)

    assert :ok = Runtime.notify("existing-group", "Subject", "Text")
    assert {:error, :notifications_unsupported} = Runtime.notification_assignment(%{}, %{})

    assert {:error, :notifications_unsupported} =
             Runtime.report_notification_condition(%{}, %{}, %{
               id: "report-1",
               key: "availability",
               order: 1,
               status: :invalidated,
               reason: "source_removed",
               observed_at: DateTime.utc_now()
             })
  end

  test "validates capability classes, condition freshness and PostgreSQL text" do
    assert {:error, :invalid_notification_capabilities} =
             Notification.validate_capabilities(%{"event_types" => ["test.check"]})

    assert {:error, :invalid_notification_capabilities} =
             Notification.validate_capabilities(%{"conditions" => true, "reminders" => true})

    assert {:ok, _} =
             Notification.validate_capabilities(%{
               "event_types" => %{"test.check" => "routine"},
               "conditions" => true,
               "freshness" => "periodic",
               "reminders" => true
             })

    assert Notification.valid_text?("Grüße\n確認", 40)
    refute Notification.valid_text?(<<"legacy", 0>>, 40)
    refute Notification.valid_text?(<<255>>, 40)
  end

  test "bounds event content and rejects recovery content on invalidation" do
    event = %{
      id: "run-1",
      type: "test.completed",
      outcome: :success,
      classification: :routine,
      occurred_at: DateTime.utc_now(),
      content: %{subject: "Completed", body: "Result persisted"}
    }

    assert :ok = Notification.validate_event(event)

    assert {:error, :invalid_notification_event} =
             Notification.validate_event(put_in(event.content.subject, "Bad\r\nHeader"))

    assert {:error, :invalid_notification_event} =
             Notification.validate_event(
               put_in(event.content.body, String.duplicate("x", 32_769))
             )

    invalidation = %{
      id: "report-2",
      key: "availability",
      order: 2,
      status: :invalidated,
      reason: "source_removed",
      observed_at: DateTime.utc_now()
    }

    assert :ok = Notification.validate_condition(invalidation)

    assert {:error, :invalid_notification_condition} =
             Notification.validate_condition(Map.put(invalidation, :content, event.content))

    assert {:error, :invalid_notification_condition} =
             Notification.validate_condition(%{invalidation | order: 0})
  end
end
