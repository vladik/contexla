# Run from platform in MIX_ENV=test on a disposable _notifications_phase1_upgrade partition.
# Apply migrations through 20270101140943, run with seed, migrate fully, then run with verify.
# Phase 2 also runs cutover and restart in separate Mix processes after verify.
import Ecto.Query

alias Contexla.Platform.{Identity, Repo, Secrets}
alias Contexla.Platform.Applications.Instance
alias Contexla.Platform.Connections.{Connection, Subscription}
alias Contexla.Platform.Identity.UserContext
alias Contexla.Platform.Notifications.{Policy, Recipient, Resource, DeliveryWorker}
alias Contexla.Platform.Scheduling.Operation

alias Contexla.Platform.Notifications.{
  Configuration,
  Decisions,
  Delivery,
  DeliveryAttempt,
  Event,
  Intake,
  Routing,
  SendWorker
}

defmodule NotificationUpgradeReceiver do
  @behaviour Plug
  def init(status), do: status

  def call(conn, status) do
    {:ok, body, conn} = Plug.Conn.read_body(conn)
    %{"body" => "Original body"} = Jason.decode!(body)
    Plug.Conn.send_resp(conn, status, "")
  end
end

partition = System.fetch_env!("MIX_TEST_PARTITION")

unless Mix.env() == :test and String.starts_with?(partition, "_notifications_phase1_upgrade") and
         Repo.config()[:database] == "contexla_test#{partition}" do
  raise "Use a disposable Notifications upgrade partition"
end

Logger.configure(level: :warning)
{:ok, _} = Application.ensure_all_started(:ecto_sql)
{:ok, _} = Repo.start_link(pool: DBConnection.ConnectionPool)

group_id = "70b9511b-427c-4d10-a356-962066fe879d"
recipient_id = "b6de11db-b9ef-4d7e-951b-829ae9cb9be9"

start_workers = fn status ->
  {:ok, _} = Application.ensure_all_started(:oban)
  {:ok, _} = Application.ensure_all_started(:bandit)
  {:ok, _} = Application.ensure_all_started(:finch)

  oban_config =
    Keyword.merge(Application.fetch_env!(:contexla, Oban),
      testing: :disabled,
      queues: false,
      plugins: false,
      peer: false
    )

  {:ok, _} = Oban.start_link(oban_config)
  {:ok, _} = Finch.start_link(name: Contexla.Platform.Finch)

  {:ok, _} =
    Bandit.start_link(plug: {NotificationUpgradeReceiver, status}, ip: {127, 0, 0, 1}, port: 4119)
end

case System.argv() do
  ["seed"] ->
    %{rows: [[nil]]} = Repo.query!("SELECT to_regclass('notification_resources')")
    password = Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)

    {:ok, user} =
      Identity.create_user(%{
        email: "notification-migration@example.invalid",
        name: "Migration fixture",
        password: password
      })

    user = user |> Ecto.Changeset.change(role: :admin) |> Repo.update!()
    ctx = UserContext.for_user(user)

    Repo.query!(
      "INSERT INTO notification_groups (id, name, inserted_at, updated_at) VALUES ($1::text::uuid, 'Legacy fixture', now(), now())",
      [group_id]
    )

    Repo.insert!(%Recipient{
      id: recipient_id,
      group_id: group_id,
      channel: "webhook_url",
      address: "https://secured.local/fixture"
    })

    for {slot, payload} <- [
          {"address", %{"url" => "http://127.0.0.1:4119/verification-fixture"}},
          {"signing_secret",
           %{"secret" => Base.encode16(:crypto.strong_rand_bytes(32), case: :lower)}}
        ] do
      {:ok, secret} = Secrets.create(ctx, %{name: "Migration fixture #{slot}"}, payload)
      {:ok, _} = Secrets.assign(ctx, secret.id, "notification_recipient", recipient_id, slot)
    end

    application = %Instance{
      application_id: "com.contexla.verification.fixture",
      application_version: "0.1.0",
      config: %{},
      created_by_user_id: user.id
    }

    first = Repo.insert!(%{application | name: "Active fixture", status: :active})
    second = Repo.insert!(%{application | name: "Archived fixture", status: :archived})
    connection = Repo.insert!(%Connection{name: "Connection fixture", connector_key: "fixture"})

    for {instance, operation, group} <- [
          {first, "fixture.configured", group_id},
          {first, "fixture.off", nil},
          {second, "fixture.archived", group_id}
        ] do
      Repo.insert!(%Operation{
        application_instance_id: instance.id,
        operation_id: operation,
        cron_expression: "* * * * *",
        notification_group_id: group
      })
    end

    Repo.insert!(%Subscription{
      application_instance_id: first.id,
      connection_id: connection.id,
      operation_id: "fixture.webhook",
      notification_group_id: group_id,
      enabled: false
    })

    DeliveryWorker.new(%{
      "recipient_id" => recipient_id,
      "subject" => "Queued fixture",
      "body" => "Original body",
      "metadata" => %{}
    })
    |> Repo.insert!()

    IO.puts("Seeded baseline assignments, encrypted slots and one pending legacy job.")

  ["verify"] ->
    [%Policy{key: "default"}] = Repo.all(Policy)
    %Recipient{group_id: ^group_id} = Repo.get!(Recipient, recipient_id)

    {:ok, %{"url" => "http://127.0.0.1:4119/verification-fixture"}, 1} =
      Secrets.resolve_for_use("notification_recipient", recipient_id, "address")

    {:ok, %{"secret" => signing_value}, 1} =
      Secrets.resolve_for_use("notification_recipient", recipient_id, "signing_secret")

    true = byte_size(signing_value) == 64

    for {operation, expected_group, status} <- [
          {"fixture.configured", group_id, :active},
          {"fixture.off", nil, :active},
          {"fixture.archived", group_id, :inactive}
        ] do
      %Operation{id: id, notification_group_id: ^expected_group} =
        Repo.get_by!(Operation, operation_id: operation)

      %Resource{authority: :legacy, scope: :platform, group_id: ^expected_group, status: ^status} =
        Repo.get_by!(Resource, source_type: "platform.schedule", source_id: id)
    end

    %Subscription{id: id, notification_group_id: ^group_id, enabled: false} =
      Repo.get_by!(Subscription, operation_id: "fixture.webhook")

    %Resource{authority: :legacy, group_id: ^group_id, status: :inactive} =
      Repo.get_by!(Resource, source_type: "platform.subscription", source_id: id)

    [
      %Oban.Job{
        state: "available",
        args: %{"recipient_id" => ^recipient_id, "body" => "Original body"}
      }
    ] = Repo.all(Oban.Job)

    0 = Repo.aggregate(Contexla.Platform.Notifications.Event, :count)
    0 = Repo.aggregate(Contexla.Platform.Notifications.Delivery, :count)

    IO.puts(
      "Verified four staged assignments, untouched legacy writers, Secrets and pending job. Zero new intents or deliveries."
    )

  ["cutover"] ->
    start_workers.(503)
    [%Oban.Job{} = old] = Repo.all(Oban.Job)

    ambiguous =
      DeliveryWorker.new(Map.put(old.args, "body", "Ambiguous earlier attempt"))
      |> Ecto.Changeset.put_change(:attempt, 1)
      |> Repo.insert!()

    %{success: 2} = Oban.drain_queue(queue: :default)

    %Event{status: :pending} =
      pending = Repo.get_by!(Event, occurrence_key: "legacy-delivery/#{old.id}")

    %Event{status: :uncertain} =
      Repo.get_by!(Event, occurrence_key: "legacy-delivery/#{ambiguous.id}")

    results =
      [pending.id, pending.id]
      |> Task.async_stream(&Decisions.process(&1, Configuration.database_now()),
        max_concurrency: 2
      )
      |> Enum.map(fn {:ok, result} -> result end)

    true = Enum.any?(results, &match?({:ok, :already_processed}, &1))
    true = Enum.any?(results, &match?({:ok, %Event{status: :targeted}}, &1))
    [%Delivery{} = delivery] = Repo.all(Delivery)
    %{failure: 1} = Oban.drain_queue(queue: :default)
    %Delivery{status: :retrying, attempt_count: 1} = Repo.get!(Delivery, delivery.id)

    true =
      Repo.exists?(
        from j in Oban.Job,
          where:
            j.worker == "Contexla.Platform.Notifications.SendWorker" and j.state == "retryable"
      )

    IO.puts(
      "Imported one old job, historically marked an ambiguous job, raced two PostgreSQL decisions and persisted one retryable send."
    )

  ["restart"] ->
    start_workers.(204)
    [%Delivery{status: :retrying, attempt_count: 1} = delivery] = Repo.all(Delivery)
    old_id = delivery.id
    before = DateTime.add(Configuration.database_now(), -1, :second)
    Repo.update!(Ecto.Changeset.change(delivery, next_attempt_at: before))
    worker = Oban.Worker.to_string(SendWorker)

    Repo.update_all(from(j in Oban.Job, where: j.worker == ^worker and j.state == "retryable"),
      set: [scheduled_at: before]
    )

    %{success: 1} = Oban.drain_queue(queue: :default, with_scheduled: true)
    [%Delivery{id: ^old_id, status: :accepted, attempt_count: 2}] = Repo.all(Delivery)

    [:accepted, :transient_failure] =
      Repo.all(from a in DeliveryAttempt, select: a.outcome) |> Enum.sort()

    IO.puts(
      "After process restart, Oban delivered the queued retry under the original key and retained both attempts."
    )

  ["concurrent"] ->
    start_workers.(204)

    ctx =
      UserContext.for_user(
        Repo.get_by!(Identity.User, email: "notification-migration@example.invalid")
      )

    source = %{type: "platform.test", id: "notifications"}

    {:ok, _} =
      Contexla.Platform.Notifications.put_platform_assignment(ctx, source, %{
        "group_id" => group_id
      })

    {:ok, _, identity} = Contexla.Platform.Notifications.Source.platform(ctx, source)
    owner = self()

    edit =
      Task.async(fn ->
        Repo.transact(fn ->
          {:ok, nil, _} =
            Contexla.Platform.Notifications.add_recipient(ctx, group_id, %{
              "channel" => "email",
              "address" => "new-target@example.invalid"
            })

          send(owner, :membership_written)

          receive do
            :commit_membership -> {:ok, :added}
          after
            5_000 -> {:error, :fixture_timeout}
          end
        end)
      end)

    receive do
      :membership_written -> :ok
    after
      5_000 -> raise "Membership edit did not start"
    end

    {:ok, stamp} = Routing.capture(identity)

    report = %{
      id: "pre-commit",
      key: "fixture",
      order: 1,
      status: :active,
      observed_at: Configuration.database_now(),
      routing_stamp: stamp,
      content: %{subject: "Fixture", body: "Condition observation"}
    }

    send(edit.pid, :commit_membership)
    {:ok, :added} = Task.await(edit)
    {:ok, %{intent_id: id}} = Intake.submit(identity, :report, report)
    {:ok, _} = Decisions.process(id, Configuration.database_now())
    0 = Repo.aggregate(from(d in Delivery, where: d.kind == :opening), :count)

    {:ok, stamp} = Routing.capture(identity)

    fresh = %{
      report
      | id: "post-commit",
        order: 2,
        observed_at: Configuration.database_now(),
        routing_stamp: stamp
    }

    outcomes =
      [fresh, fresh]
      |> Task.async_stream(&Intake.submit(identity, :report, &1), max_concurrency: 2)
      |> Enum.map(fn {:ok, result} -> result end)

    [{:ok, %{intent_id: accepted}}] = Enum.reject(outcomes, &(&1 == {:ok, :duplicate}))
    {:ok, _} = Decisions.process(accepted, Configuration.database_now())
    2 = Repo.aggregate(from(d in Delivery, where: d.kind == :opening), :count)

    IO.puts(
      "Independent PostgreSQL connections proved duplicate intake and post-commit routing freshness."
    )

  _ ->
    raise "Pass seed, verify, cutover, restart or concurrent"
end
