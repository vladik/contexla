defmodule Contexla.Platform.Test.Notifications.EngineTest do
  use Contexla.Platform.Test.Support.DataCase, async: false

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Platform.Delivery.Engine
  alias Contexla.Platform.Delivery.Record, as: Delivery
  alias Contexla.Platform.Delivery.Attempt, as: DeliveryAttempt
  alias Contexla.Platform.Delivery.SendWorker
  alias Contexla.Applications.Sdk.{Instance, Runtime}
  alias Contexla.Platform.{Applications, Notifications, Secrets}

  alias Contexla.Platform.Notifications.{
    ConditionState,
    Configuration,
    Decisions,
    Dispatch,
    Event,
    History
  }

  defmodule Receiver do
    @behaviour Plug
    def init(options), do: options

    def call(conn, options) do
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(options[:test], {:webhook, conn.req_headers, body})

      response = Agent.get(options[:response], & &1)
      status = if is_map(response), do: Map.fetch!(response, conn.request_path), else: response
      if status == :stall, do: Process.sleep(6_000)

      Plug.Conn.send_resp(
        conn,
        if(status == :stall, do: 204, else: status),
        "private response fixture"
      )
    end
  end

  setup do
    ctx = user_context_fixture(admin_fixture())

    {:ok, instance} =
      Applications.create_instance(ctx, %{
        "application_id" => "com.contexla.test.application",
        "name" => "Notification fixture"
      })

    producer = %Instance{
      id: instance.id,
      application_id: instance.application_id,
      application_version: instance.application_version,
      name: instance.name,
      config: %{},
      actor_id: ctx.user.id
    }

    source = %{id: instance.id, type: "test.resource"}
    {:ok, group} = Notifications.create_group(ctx, %{"name" => "Delivery group"})
    {:ok, _} = Runtime.put_notification_assignment(producer, source, %{"group_id" => group.id})

    %{ctx: ctx, source: source, producer: producer, group: group}
  end

  test "deduplicates durable Events, checks classes, and refuses replay after retention",
       fixture do
    email(fixture, "first@example.com")
    payload = occurrence("run-1")
    assert {:ok, %{intent_id: id}} = publish(fixture, payload)
    assert {:ok, :duplicate} = publish(fixture, payload)

    assert {:error, :notification_identity_conflict} =
             publish(fixture, put_in(payload.content.body, "Changed"))

    assert {:ok, %Event{status: :targeted}} = Decisions.process(id, now())
    assert [delivery] = Repo.all(Delivery)
    assert [%Oban.Job{args: %{"delivery_id" => id}}] = Repo.all(Oban.Job)
    assert delivery.id == id
    assert {:ok, :already_processed} = Decisions.process(delivery.resource_id, now())

    assert {:ok, %{intent_id: routine}} =
             publish(fixture, %{
               occurrence("check-1")
               | type: "test.check",
                 classification: :routine
             })

    assert {:ok, %Event{reason: "event_filtered"}} = Decisions.process(routine, now())

    Repo.update!(change(delivery, status: :accepted))
    assert {:ok, :pruned} = History.prune(1, DateTime.add(now(), 2, :day))
    assert %Event{content: nil} = Repo.get!(Event, delivery.resource_id)
    assert {:ok, :duplicate} = publish(fixture, payload)
    assert {:ok, :pruned} = History.prune(1, DateTime.add(now(), 9, :day))
    refute Repo.get(Event, delivery.resource_id)

    assert {:error, :expired_notification} =
             publish(fixture, %{payload | occurred_at: DateTime.add(now(), -8, :day)})

    assert {:error, :future_notification} =
             publish(fixture, %{payload | occurred_at: DateTime.add(now(), 301, :second)})
  end

  test "old routing stamps cannot qualify newly added destinations and pending openings stay unique",
       fixture do
    first = email(fixture, "first@example.com")
    opening = report(fixture, 1, :active)
    process_report(fixture, opening)
    assert [%Delivery{destination_id: id, status: :pending}] = Repo.all(Delivery)
    assert id == first.id

    delayed = report(fixture, 2, :active)
    second = email(fixture, "second@example.com")
    process_report(fixture, delayed)
    assert Repo.aggregate(Delivery, :count) == 1
    process_report(fixture, report(fixture, 3, :active))
    assert Repo.aggregate(Delivery, :count) == 2
    assert Repo.exists?(from d in Delivery, where: d.destination_id == ^second.id)
    process_report(fixture, report(fixture, 4, :active))
    assert Repo.aggregate(Delivery, :count) == 2

    assert {:ok, :stale} =
             Runtime.report_notification_condition(fixture.producer, fixture.source, %{
               report(fixture, 2, :cleared)
               | id: "old-clear"
             })

    assert %ConditionState{status: :active, report_order: 4} = Repo.one(ConditionState)
  end

  test "late opening acceptance creates only an eligible recovery and invalidation is silent",
       fixture do
    email(fixture, "first@example.com")
    process_report(fixture, report(fixture, 1, :active))
    [opening] = Repo.all(Delivery)
    assert {:ok, {claim, attempt}} = Engine.claim(Dispatch, opening.id, opening.cycle, now())

    process_report(fixture, report(fixture, 2, :cleared))
    assert Repo.aggregate(Delivery, :count) == 1
    assert :ok = Engine.finish(Dispatch, claim, attempt, {:accepted, nil, 204}, now(), 10)
    assert :ok = Engine.finish(Dispatch, claim, attempt, {:accepted, nil, 204}, now(), 10)
    assert Repo.aggregate(from(d in Delivery, where: d.purpose == "recovery"), :count) == 1

    process_report(fixture, report(fixture, 3, :active))
    second = Repo.one!(from d in Delivery, where: d.purpose == "opening" and d.id != ^opening.id)
    assert {:ok, {claim, attempt}} = Engine.claim(Dispatch, second.id, second.cycle, now())
    process_report(fixture, report(fixture, 4, :invalidated))
    assert :ok = Engine.finish(Dispatch, claim, attempt, {:accepted, nil, 204}, now(), 10)
    assert Repo.aggregate(from(d in Delivery, where: d.purpose == "recovery"), :count) == 1
    assert %ConditionState{status: :invalidated} = Repo.one(ConditionState)
  end

  test "bounded retry claims and manual redelivery keep one delivery and audit attempts",
       fixture do
    email(fixture, "first@example.com")

    {:ok, _} =
      Runtime.put_notification_assignment(fixture.producer, fixture.source, %{
        "overrides" => %{"max_delivery_attempts" => 2}
      })

    process_report(fixture, report(fixture, 1, :active))
    delivery = Repo.one!(Delivery)

    assert {:ok, {claim, first_attempt}} = Engine.claim(Dispatch, delivery.id, 1, now())
    assert {:ok, :skip} = Engine.claim(Dispatch, delivery.id, 1, now())

    assert {:error, :delivery_transient_failure} =
             Engine.finish(
               Dispatch,
               claim,
               first_attempt,
               {:transient_failure, :fixture, 429},
               now(),
               1
             )

    due = Repo.get!(Delivery, delivery.id).next_attempt_at
    assert {:ok, {claim, second_attempt}} = Engine.claim(Dispatch, delivery.id, 1, due)

    assert :ok =
             Engine.finish(
               Dispatch,
               claim,
               second_attempt,
               {:transient_failure, :fixture, 503},
               due,
               1
             )

    process_report(fixture, report(fixture, 2, :active))
    assert %Delivery{status: :exhausted, attempt_count: 2, cycle: 1} = Repo.one(Delivery)
    assert Repo.aggregate(DeliveryAttempt, :count) == 2

    assert {:error, :unauthorized} =
             Notifications.redeliver(user_context_fixture(user_fixture()), delivery.id)

    assert {:ok, %{id: id, cycle: 2, attempt_count: 0}} =
             Notifications.redeliver(fixture.ctx, delivery.id)

    assert id == delivery.id
    assert {:error, :redelivery_unavailable} = Notifications.redeliver(fixture.ctx, delivery.id)
  end

  test "expired claims record uncertainty without resetting retry budget", fixture do
    email(fixture, "first@example.com")

    {:ok, _} =
      Runtime.put_notification_assignment(fixture.producer, fixture.source, %{
        "overrides" => %{"max_delivery_attempts" => 1}
      })

    process_report(fixture, report(fixture, 1, :active))
    delivery = Repo.one!(Delivery)
    assert {:ok, {claim, attempt}} = Engine.claim(Dispatch, delivery.id, 1, now())

    assert {:ok, :done} =
             Engine.recover(
               Dispatch,
               delivery.id,
               DateTime.add(claim.claim_expires_at, 1, :second)
             )

    assert %DeliveryAttempt{outcome: :uncertain, reason: "expired_claim"} =
             Repo.get!(DeliveryAttempt, attempt.id)

    assert %Delivery{status: :uncertain, attempt_count: 1} = Repo.get!(Delivery, delivery.id)
  end

  test "processing, retrying and permanently failed openings retain one logical delivery",
       fixture do
    email(fixture, "stable@example.com")
    process_report(fixture, report(fixture, 1, :active))
    original = Repo.one!(Delivery)
    assert {:ok, {claim, first}} = Engine.claim(Dispatch, original.id, 1, now())
    process_report(fixture, report(fixture, 2, :active))
    assert [%Delivery{id: id, status: :processing, attempt_count: 1}] = Repo.all(Delivery)
    assert id == original.id

    assert {:error, :delivery_transient_failure} =
             Engine.finish(Dispatch, claim, first, {:transient_failure, :fixture, 503}, now(), 0)

    process_report(fixture, report(fixture, 3, :active))
    assert [%Delivery{id: ^id, status: :retrying, next_attempt_at: due}] = Repo.all(Delivery)
    assert {:ok, {claim, second}} = Engine.claim(Dispatch, id, 1, due)

    assert :ok =
             Engine.finish(Dispatch, claim, second, {:permanent_failure, :fixture, 403}, due, 0)

    process_report(fixture, report(fixture, 4, :active))
    assert [%Delivery{id: ^id, status: :failed, attempt_count: 2}] = Repo.all(Delivery)
    assert {:ok, :pruned} = History.prune(1, DateTime.add(now(), 45, :day))
    assert [%Delivery{id: ^id}] = Repo.all(Delivery)
  end

  test "actual webhook uses stable signing identity and accepts only current destinations",
       fixture do
    {:ok, responses} = Agent.start_link(fn -> 503 end)

    server =
      start_supervised!(
        {Bandit,
         plug: {Receiver, [test: self(), response: responses]},
         scheme: :http,
         ip: {127, 0, 0, 1},
         port: 0}
      )

    {:ok, {{127, 0, 0, 1}, port}} = ThousandIsland.listener_info(server)
    url = "http://127.0.0.1:#{port}/hook"

    assert {:ok, _, recipient} =
             Notifications.add_recipient(fixture.ctx, fixture.group.id, %{
               "channel" => "webhook_url",
               "address" => url
             })

    assert {:ok, %{intent_id: event_id}} = publish(fixture, occurrence("webhook"))
    assert {:ok, _} = Decisions.process(event_id, now())
    delivery = Repo.one!(Delivery)
    job = %Oban.Job{args: %{"delivery_id" => delivery.id, "cycle" => 1}}
    assert {:error, :delivery_transient_failure} = SendWorker.perform(job)
    assert_receive {:webhook, headers, _}, 2_000

    assert {"x-contexla-delivery-id", delivery_id} =
             List.keyfind(headers, "x-contexla-delivery-id", 0)

    assert delivery_id == delivery.id

    replacement = Base.encode16(:crypto.strong_rand_bytes(32), case: :lower)

    assert {:ok, _} =
             Secrets.replace_for_slot(
               fixture.ctx,
               "notification_recipient",
               recipient.id,
               "signing_secret",
               %{"secret" => replacement}
             )

    Agent.update(responses, fn _ -> 204 end)
    due = Repo.get!(Delivery, delivery.id).next_attempt_at

    Repo.update!(
      change(Repo.get!(Delivery, delivery.id), next_attempt_at: DateTime.add(due, -120, :second))
    )

    assert :ok = SendWorker.perform(job)
    assert_receive {:webhook, headers, body}, 2_000
    assert %{"subject" => "Completed", "body" => "Fixture result."} = Jason.decode!(body)

    signature =
      :crypto.mac(:hmac, :sha256, Base.decode16!(replacement, case: :lower), body)
      |> Base.encode16(case: :lower)

    assert {"x-contexla-signature", "sha256=" <> ^signature} =
             List.keyfind(headers, "x-contexla-signature", 0)

    assert {"x-contexla-delivery-id", ^delivery_id} =
             List.keyfind(headers, "x-contexla-delivery-id", 0)

    assert {:ok, %{intent_id: next}} = publish(fixture, occurrence("next"))
    assert {:ok, _} = Decisions.process(next, now())
    target = Repo.get_by!(Delivery, resource_id: next)

    assert {:ok, _} =
             Secrets.replace_for_slot(
               fixture.ctx,
               "notification_recipient",
               recipient.id,
               "address",
               %{"url" => url <> "/replacement"}
             )

    assert :ok = SendWorker.perform(%Oban.Job{args: %{"delivery_id" => target.id, "cycle" => 1}})
    refute_receive {:webhook, _, _}, 100
    assert %Delivery{status: :suppressed} = Repo.get!(Delivery, target.id)
  end

  test "muted active conditions resume once and bound reminders without catch-up", fixture do
    email(fixture, "muted@example.com")
    deadline = DateTime.add(now(), 60, :second)

    assert {:ok, _} =
             Runtime.put_notification_assignment(fixture.producer, fixture.source, %{
               "overrides" => %{
                 "muted_until" => DateTime.to_iso8601(deadline),
                 "reminders_enabled" => true,
                 "reminder_interval_seconds" => 900,
                 "max_reminders" => 1
               }
             })

    process_report(fixture, report(fixture, 1, :active))
    refute Repo.exists?(Delivery)
    state = Repo.one!(ConditionState)
    assert state.due_at == deadline
    assert {:ok, _} = Decisions.due(state.id, DateTime.add(deadline, 1, :second))
    assert [opening] = Repo.all(Delivery)

    assert {:ok, {claim, attempt}} =
             Engine.claim(Dispatch, opening.id, 1, DateTime.add(deadline, 1, :second))

    assert :ok =
             Engine.finish(
               Dispatch,
               claim,
               attempt,
               {:accepted, nil, nil},
               DateTime.add(deadline, 2, :second),
               1
             )

    assert {:ok, _} = Decisions.due(state.id, DateTime.add(deadline, 3, :hour))
    assert {:ok, :not_due} = Decisions.due(state.id, DateTime.add(deadline, 4, :hour))
    assert Repo.aggregate(from(d in Delivery, where: d.purpose == "reminder"), :count) == 1
  end

  test "initial clear is silent and an invalidated key does not change another episode",
       fixture do
    email(fixture, "multi-condition@example.com")
    process_report(fixture, report(fixture, 1, :cleared))
    refute Repo.exists?(Delivery)
    process_report(fixture, report(fixture, 2, :active))

    process_report(fixture, %{
      report(fixture, 1, :active)
      | key: "secondary",
        id: "secondary-open"
    })

    assert Repo.aggregate(Delivery, :count) == 2
    process_report(fixture, report(fixture, 3, :invalidated))
    assert Repo.get_by!(ConditionState, condition_key: "secondary").status == :active

    status =
      from(d in Delivery, order_by: d.status, select: d.status) |> Repo.all() |> Enum.sort()

    assert status == [:pending, :suppressed]
  end

  test "a fresh report after Group reassignment does not duplicate an accepted old opening",
       fixture do
    first = email(fixture, "original@example.com")
    process_report(fixture, report(fixture, 1, :active))
    opening = Repo.one!(Delivery)
    assert opening.destination_id == first.id

    delayed = report(fixture, 2, :active)
    {:ok, replacement} = Notifications.create_group(fixture.ctx, %{"name" => "Replacement group"})
    second = email(%{fixture | group: replacement}, "replacement@example.com")

    assert {:ok, _} =
             Runtime.put_notification_assignment(fixture.producer, fixture.source, %{
               "group_id" => replacement.id
             })

    process_report(fixture, delayed)
    assert Repo.aggregate(Delivery, :count) == 1
    assert {:ok, :skip} = Engine.claim(Dispatch, opening.id, 1, now())
    process_report(fixture, report(fixture, 3, :active))
    assert %Delivery{status: :pending} = Repo.get_by!(Delivery, destination_id: second.id)
  end

  test "Swoosh receives separate persisted deliveries and history remains scoped", fixture do
    config = Application.fetch_env!(:contexla, Contexla.Platform.Mailer)

    Application.put_env(
      :contexla,
      Contexla.Platform.Mailer,
      Keyword.put(config, :adapter, Swoosh.Adapters.Test)
    )

    on_exit(fn -> Application.put_env(:contexla, Contexla.Platform.Mailer, config) end)
    first = email(fixture, "alpha@example.com")
    second = email(fixture, "beta@example.com")
    assert {:ok, %{intent_id: id}} = publish(fixture, occurrence("email-test"))
    assert {:ok, _} = Decisions.process(id, now())

    for key <- [first.id, second.id] do
      delivery = Repo.get_by!(Delivery, destination_id: key)

      assert :ok =
               SendWorker.perform(%Oban.Job{args: %{"delivery_id" => delivery.id, "cycle" => 1}})

      assert_receive {:email, %Swoosh.Email{subject: "Completed", headers: headers}}
      assert headers["X-Contexla-Delivery-Id"] == delivery.id
    end

    assert {:ok, %{event: event, deliveries: deliveries}} =
             Notifications.get_history(fixture.ctx, id)

    assert Enum.all?(deliveries, fn delivery ->
             delivery.status == :accepted and
               match?([%DeliveryAttempt{outcome: :accepted}], delivery.attempts)
           end)

    operator = user_context_fixture(user_fixture())
    assert {:error, :not_found} = Notifications.list_history(operator, %{})

    assert {:ok, [^event]} =
             Notifications.list_history(operator, %{
               resource_id: event.resource_id,
               delivery_status: :accepted,
               limit: 1
             })

    assert {:error, :not_found} = Notifications.get_history(operator, Ecto.UUID.generate())
  end

  test "reactivation rejects pre-boundary observations and invalidates old work", fixture do
    email(fixture, "archive@example.com")
    process_report(fixture, report(fixture, 1, :active))
    old = Repo.one!(Delivery)
    pre_boundary = report(fixture, 2, :active)

    assert {:ok, :inactive} =
             Runtime.deactivate_notification_resource(fixture.producer, fixture.source)

    assert {:ok, :active} =
             Runtime.reactivate_notification_resource(fixture.producer, fixture.source)

    assert {:ok, :stale} =
             Runtime.report_notification_condition(fixture.producer, fixture.source, pre_boundary)

    assert {:ok, :skip} = Engine.claim(Dispatch, old.id, 1, now())
    process_report(fixture, report(fixture, 3, :active))
    assert Repo.aggregate(Delivery, :count) == 2
    refute Repo.one!(ConditionState).episode_id == old.correlation_id
  end

  test "database rejection of the Oban insert leaves the accepted intent recoverable", fixture do
    email(fixture, "queue-failure@example.com")
    assert {:ok, %{intent_id: id}} = publish(fixture, occurrence("failure-and-restart"))

    Repo.query!(
      "ALTER TABLE oban_jobs ADD CONSTRAINT notifications_test_queue_failure CHECK (worker <> 'Contexla.Platform.Delivery.SendWorker')"
    )

    assert {:error, :notification_processing_failed} = Decisions.process(id, now())
    assert %Event{status: :pending} = Repo.get!(Event, id)
    refute Repo.exists?(Delivery)
    Repo.query!("ALTER TABLE oban_jobs DROP CONSTRAINT notifications_test_queue_failure")
    assert :ok = Contexla.Platform.Notifications.SweepWorker.perform(%Oban.Job{})
    assert %Event{status: :targeted} = Repo.get!(Event, id)
    assert Repo.aggregate(Delivery, :count) == 1
  end

  defp now, do: Configuration.database_now()

  test "destination outcomes remain independent and timeout is never treated as success",
       fixture do
    {:ok, responses} =
      Agent.start_link(fn ->
        %{"/accepted" => 204, "/transient" => 429, "/denied" => 403, "/slow" => :stall}
      end)

    server =
      start_supervised!(
        {Bandit,
         plug: {Receiver, [test: self(), response: responses]},
         scheme: :http,
         ip: {127, 0, 0, 1},
         port: 0}
      )

    {:ok, {{127, 0, 0, 1}, port}} = ThousandIsland.listener_info(server)

    registrations =
      for {path, expected} <- [
            {"accepted", :accepted},
            {"transient", :retrying},
            {"denied", :failed},
            {"slow", :retrying}
          ] do
        assert {:ok, _, recipient} =
                 Notifications.add_recipient(fixture.ctx, fixture.group.id, %{
                   "channel" => "webhook_url",
                   "address" => "http://127.0.0.1:#{port}/#{path}"
                 })

        {recipient.id, expected}
      end

    assert {:ok, %{intent_id: id}} = publish(fixture, occurrence("mixed-outcomes"))
    assert {:ok, _} = Decisions.process(id, now())

    for {recipient_id, expected} <- registrations do
      delivery = Repo.get_by!(Delivery, destination_id: recipient_id)
      result = SendWorker.perform(%Oban.Job{args: %{"delivery_id" => delivery.id, "cycle" => 1}})

      assert result ==
               if(expected == :retrying, do: {:error, :delivery_transient_failure}, else: :ok)

      assert %Delivery{status: ^expected, attempt_count: 1} = Repo.get!(Delivery, delivery.id)
    end

    assert [:accepted, :permanent_failure, :transient_failure, :uncertain] =
             Repo.all(from a in DeliveryAttempt, select: a.outcome) |> Enum.sort()

    assert Repo.aggregate(Delivery, :count) == 4
  end

  test "transport acceptance followed by persistence interruption retains uncertainty and retries with the same key",
       fixture do
    {:ok, responses} = Agent.start_link(fn -> 204 end)

    server =
      start_supervised!(
        {Bandit,
         plug: {Receiver, [test: self(), response: responses]},
         scheme: :http,
         ip: {127, 0, 0, 1},
         port: 0}
      )

    {:ok, {{127, 0, 0, 1}, port}} = ThousandIsland.listener_info(server)

    {:ok, _, _} =
      Notifications.add_recipient(fixture.ctx, fixture.group.id, %{
        "channel" => "webhook_url",
        "address" => "http://127.0.0.1:#{port}/interrupt"
      })

    {:ok, %{intent_id: id}} = publish(fixture, occurrence("outcome-interruption"))
    {:ok, _} = Decisions.process(id, now())
    delivery = Repo.one!(Delivery)
    job = %Oban.Job{args: %{"delivery_id" => delivery.id, "cycle" => 1}}

    Repo.query!(
      "ALTER TABLE delivery_attempts ADD CONSTRAINT notifications_test_outcome CHECK (outcome IS DISTINCT FROM 'accepted')"
    )

    assert {:error, :delivery_outcome_not_recorded} = SendWorker.perform(job)
    assert_receive {:webhook, headers, _}, 1_000

    assert {"x-contexla-delivery-id", stable_id} =
             List.keyfind(headers, "x-contexla-delivery-id", 0)

    assert %Delivery{status: :processing} = processing = Repo.get!(Delivery, delivery.id)

    Repo.query!("ALTER TABLE delivery_attempts DROP CONSTRAINT notifications_test_outcome")

    assert {:ok, _} =
             Engine.recover(
               Dispatch,
               delivery.id,
               DateTime.add(processing.claim_expires_at, 1, :second)
             )

    assert [%DeliveryAttempt{outcome: :uncertain}] = Repo.all(DeliveryAttempt)
    retry = Repo.get!(Delivery, delivery.id)
    Repo.update!(change(retry, next_attempt_at: DateTime.add(now(), -1, :second)))
    assert :ok = SendWorker.perform(job)
    assert_receive {:webhook, headers, _}, 1_000

    assert {"x-contexla-delivery-id", ^stable_id} =
             List.keyfind(headers, "x-contexla-delivery-id", 0)

    assert %Delivery{status: :accepted, attempt_count: 2} = Repo.get!(Delivery, delivery.id)
  end

  test "expired queued openings and retries remain the same delivery until a fresh observation",
       fixture do
    email(fixture, "freshness@example.com")
    report = report(fixture, 1, :active)
    expiry = DateTime.add(report.observed_at, 60, :second)
    process_report(fixture, Map.put(report, :valid_until, expiry))
    opening = Repo.one!(Delivery)
    assert {:ok, :skip} = Engine.claim(Dispatch, opening.id, 1, expiry)

    assert %Delivery{status: :suppressed, attempt_count: 0, last_reason: "stale_observation"} =
             Repo.get!(Delivery, opening.id)

    renewed = report(fixture, 2, :active)
    expiry = DateTime.add(renewed.observed_at, 60, :second)
    process_report(fixture, Map.put(renewed, :valid_until, expiry))
    assert {:ok, {claim, attempt}} = Engine.claim(Dispatch, opening.id, 1, now())

    assert {:error, :delivery_transient_failure} =
             Engine.finish(
               Dispatch,
               claim,
               attempt,
               {:transient_failure, :fixture, 503},
               now(),
               1
             )

    assert {:ok, :skip} = Engine.claim(Dispatch, opening.id, 1, DateTime.add(expiry, 30, :second))

    assert %Delivery{attempt_count: 1, last_reason: "stale_observation"} =
             Repo.get!(Delivery, opening.id)

    process_report(fixture, report(fixture, 3, :active))
    assert [%Delivery{id: id, attempt_count: 1, status: :pending}] = Repo.all(Delivery)
    assert id == opening.id
    assert %ConditionState{status: :active} = Repo.one!(ConditionState)
  end

  test "current severity gates openings, scheduled processing and retries", fixture do
    email(fixture, "severity@example.com")

    assert {:ok, _} =
             Runtime.put_notification_assignment(fixture.producer, fixture.source, %{
               "overrides" => %{"severities" => ["critical"], "reminders_enabled" => true}
             })

    process_report(fixture, Map.put(report(fixture, 1, :active), :severity, "notice"))
    refute Repo.exists?(Delivery)
    state = Repo.one!(ConditionState)
    assert state.severity == "notice"
    assert {:ok, _} = Decisions.due(state.id, DateTime.add(state.due_at, 10, :second))
    refute Repo.exists?(Delivery)
    process_report(fixture, Map.put(report(fixture, 2, :active), :severity, "critical"))
    opening = Repo.one!(Delivery)
    process_report(fixture, Map.put(report(fixture, 3, :active), :severity, "notice"))
    assert {:ok, :skip} = Engine.claim(Dispatch, opening.id, 1, now())
    assert %Delivery{last_reason: "severity_filtered"} = Repo.get!(Delivery, opening.id)
  end

  test "address reassignment cannot revive old revisions", fixture do
    {:ok, _, recipient} =
      Notifications.add_recipient(fixture.ctx, fixture.group.id, %{
        "channel" => "webhook_url",
        "address" => "http://127.0.0.1:9001/original"
      })

    {:ok, before} = Runtime.capture_notification_routing(fixture.producer, fixture.source)

    {:ok, original} =
      Secrets.get_usage_for_slot("notification_recipient", recipient.id, "address")

    {:ok, alternate} =
      Secrets.create(fixture.ctx, %{name: "Address change"}, %{
        "url" => "http://127.0.0.1:9001/alternate"
      })

    {:ok, _} =
      Secrets.assign(fixture.ctx, alternate.id, "notification_recipient", recipient.id, "address")

    {:ok, _} =
      Secrets.assign(
        fixture.ctx,
        original.secret_id,
        "notification_recipient",
        recipient.id,
        "address"
      )

    {:ok, recycled} = Runtime.capture_notification_routing(fixture.producer, fixture.source)
    refute recycled["destinations"] == before["destinations"]

    assert :ok = Secrets.unassign(fixture.ctx, "notification_recipient", recipient.id, "address")

    {:ok, _} =
      Secrets.assign(
        fixture.ctx,
        original.secret_id,
        "notification_recipient",
        recipient.id,
        "address"
      )

    {:ok, recreated} = Runtime.capture_notification_routing(fixture.producer, fixture.source)
    refute recreated["destinations"] == recycled["destinations"]
  end

  test "delivery and attempt pages preserve distinct cursor order and authorization", fixture do
    for index <- 1..111, do: email(fixture, "page-#{index}@example.com")
    {:ok, %{intent_id: id}} = publish(fixture, occurrence("history-page"))
    {:ok, _} = Decisions.process(id, now())
    assert {:ok, first} = Notifications.list_deliveries(fixture.ctx, id, limit: 100)

    assert {:ok, second} =
             Notifications.list_deliveries(fixture.ctx, id, after: first.next_cursor)

    assert length(first.entries) == 100 and length(second.entries) == 11
    assert second.next_cursor == nil
    assert length(Enum.uniq_by(first.entries ++ second.entries, & &1.id)) == 111
    [delivery | _] = first.entries

    for cycle <- 1..4 do
      Repo.insert!(%DeliveryAttempt{
        delivery_id: delivery.id,
        cycle: cycle,
        number: 1,
        origin: :automatic,
        claimed_at: now()
      })
    end

    assert {:ok, first_attempts} = Notifications.list_attempts(fixture.ctx, delivery.id, limit: 2)

    assert {:ok, second_attempts} =
             Notifications.list_attempts(fixture.ctx, delivery.id,
               after: first_attempts.next_cursor
             )

    assert Enum.map(first_attempts.entries ++ second_attempts.entries, & &1.cycle) == [4, 3, 2, 1]
    assert {:error, :not_found} = Notifications.list_attempts(fixture.ctx, Ecto.UUID.generate())
  end

  defp email(fixture, address) do
    {:ok, nil, recipient} =
      Notifications.add_recipient(fixture.ctx, fixture.group.id, %{
        "channel" => "email",
        "address" => address
      })

    recipient
  end

  defp occurrence(id),
    do: %{
      id: id,
      type: "test.completed",
      outcome: :success,
      classification: :ordinary,
      occurred_at: now(),
      content: %{subject: "Completed", body: "Fixture result."}
    }

  defp publish(fixture, event),
    do: Runtime.publish_notification_event(fixture.producer, fixture.source, event)

  defp report(fixture, order, status) do
    {:ok, stamp} = Runtime.capture_notification_routing(fixture.producer, fixture.source)

    attrs = %{
      id: "report-#{order}",
      key: "availability",
      order: order,
      status: status,
      observed_at: now(),
      routing_stamp: stamp
    }

    if status == :invalidated,
      do: Map.put(attrs, :reason, "source_removed"),
      else: Map.put(attrs, :content, %{subject: "Availability", body: "Fixture observation."})
  end

  defp process_report(fixture, attrs) do
    assert {:ok, %{intent_id: id}} =
             Runtime.report_notification_condition(fixture.producer, fixture.source, attrs)

    assert {:ok, _} = Decisions.process(id, now())
  end
end
