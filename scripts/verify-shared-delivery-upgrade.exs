# Run from platform using MIX_ENV=test and a fresh _shared_delivery_upgrade partition.
# Migrate to the starting checkpoint, run seed, migrate to current, then run verify.
import Ecto.Query

alias Contexla.Platform.{Identity, Repo, Secrets, Webhooks}
alias Contexla.Platform.Applications.Instance
alias Contexla.Platform.Delivery.{Attempt, Engine, Record, SendWorker}
alias Contexla.Platform.Identity.UserContext
alias Contexla.Platform.Operations.Run
alias Contexla.Platform.Webhooks.{DispatchWorker, Endpoint}

defmodule SharedDeliveryUpgradeReceiver do
  @behaviour Plug
  def init(options), do: options

  def call(conn, options) do
    {:ok, body, conn} = Plug.Conn.read_body(conn)
    [signed] = Plug.Conn.get_req_header(conn, "x-contexla-signature")
    signature = :crypto.mac(:hmac, :sha256, options[:key], body) |> Base.encode16(case: :lower)
    "sha256=" <> ^signature = signed
    [id] = Plug.Conn.get_req_header(conn, "x-contexla-delivery-id")
    [event] = Plug.Conn.get_req_header(conn, "x-contexla-event")
    %{"delivery_id" => ^id, "event" => ^event, "operation_run_id" => run_id} = Jason.decode!(body)
    true = is_binary(run_id)
    send(options[:receiver], {:accepted, id})
    Plug.Conn.send_resp(conn, 204, "")
  end
end

partition = System.fetch_env!("MIX_TEST_PARTITION")

unless Mix.env() == :test and String.starts_with?(partition, "_shared_delivery_upgrade") and
         Repo.config()[:database] == "contexla_test#{partition}" do
  raise "Use a disposable shared Delivery upgrade partition"
end

Logger.configure(level: :warning)
{:ok, _} = Application.ensure_all_started(:ecto_sql)
{:ok, _} = Repo.start_link(pool: DBConnection.ConnectionPool)

ref = %{
  pending: "c94e8843-e3fa-4a5d-86b2-462d2c9bb415",
  retrying: "8247c64e-9329-4a18-9da9-d44eaedd6753",
  uncertain: "3f0bd9ae-c464-423e-81cb-4bec31777686",
  accepted: "6cc275da-6e7d-489b-98a3-fc7ae56dda22",
  duplicate: "e1fefdf8-b67a-48b7-98f4-16fa7d0206dd",
  notification: "877fbc8d-842e-4e00-94e0-0d26d04c2f0a",
  notification_attempt: "cd5f2e0d-e3be-4908-b9bc-3d48cb6c492a"
}

key = String.duplicate("65", 32)
port = if String.contains?(partition, "phase2"), do: 4220, else: 4219
url = "http://127.0.0.1:#{port}/phase-2b"

case System.argv() do
  ["seed"] ->
    %{rows: [[nil]]} = Repo.query!("SELECT to_regclass('deliveries')")
    password = Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)

    {:ok, user} =
      Identity.create_user(%{
        email: "delivery-upgrade@example.invalid",
        name: "Delivery upgrade fixture",
        password: password
      })

    user = Repo.update!(Ecto.Changeset.change(user, role: :admin))
    ctx = UserContext.for_user(user)

    instance =
      Repo.insert!(%Instance{
        application_id: "com.contexla.delivery.fixture",
        application_version: "0.1.0",
        name: "Delivery migration fixture",
        status: :active,
        created_by_user_id: user.id
      })

    endpoint =
      Repo.insert!(%Endpoint{
        application_instance_id: instance.id,
        name: "Fixture endpoint",
        signing_prefix: String.slice(key, 0, 8),
        events: ["operation.completed"]
      })

    for {slot, payload} <- [{"url", %{"url" => url}}, {"signing_secret", %{"secret" => key}}] do
      {:ok, secret} = Secrets.create(ctx, %{name: "Migration fixture #{slot}"}, payload)

      Repo.query!(
        """
        INSERT INTO secret_usages (id, secret_id, resource_type, resource_id, slot, inserted_at)
        VALUES (gen_random_uuid(), $1::text::uuid, 'webhook_endpoint', $2, $3, now() - interval '1 minute')
        """,
        [secret.id, endpoint.id, slot]
      )
    end

    started = DateTime.add(DateTime.utc_now(:second), -30)
    completed = DateTime.add(started, 1)
    job_time = %{completed | microsecond: {0, 6}}

    make_run = fn ->
      Repo.insert!(%Run{
        application_instance_id: instance.id,
        application_id: instance.application_id,
        application_version: instance.application_version,
        operation_id: "fixture.operation",
        status: :succeeded,
        started_at: started,
        completed_at: completed
      })
    end

    runs = Enum.into([:pending, :retrying, :uncertain, :accepted], %{}, &{&1, make_run.()})

    for {type, legacy_status, count, http, job_state, job_attempt} <- [
          {:pending, "pending", 0, nil, "available", 0},
          {:retrying, "failed", 1, 503, "retryable", 1},
          {:uncertain, "failed", 1, 503, "executing", 2},
          {:accepted, "delivered", 1, 204, "completed", 1},
          {:duplicate, "pending", 0, nil, "available", 0}
        ] do
      run = runs[if(type == :duplicate, do: :pending, else: type)]
      id = ref[type]

      Repo.query!(
        """
        INSERT INTO webhook_deliveries
          (id, endpoint_id, event_type, operation_run_id, status, attempt_count, response_status,
           error, attempted_at, inserted_at)
        VALUES ($1::text::uuid, $2::text::uuid, 'operation.completed', $3::text::uuid, $4, $5, $6,
           $7, $8, now())
        """,
        [
          id,
          endpoint.id,
          run.id,
          legacy_status,
          count,
          http,
          "unsafe legacy detail",
          if(count > 0, do: completed)
        ]
      )

      Repo.insert!(%Oban.Job{
        args: %{"delivery_id" => id},
        worker: "Contexla.Platform.Webhooks.DeliveryWorker",
        queue: "default",
        state: job_state,
        attempt: job_attempt,
        max_attempts: 5,
        scheduled_at: job_time,
        attempted_at: if(job_attempt > 0, do: job_time),
        inserted_at: job_time
      })
    end

    run = runs.pending
    # Preserve the old fan-out job shape and prove it cannot duplicate the
    # pending record during or after compatibility processing.
    job =
      DispatchWorker.new(%{
        instance_id: instance.id,
        run_id: run.id,
        event_type: "operation.completed"
      })

    Repo.insert!(job)

    if Repo.query!("SELECT to_regclass('notification_deliveries')").rows != [[nil]] do
      %{rows: [[event]]} =
        Repo.query!("""
        INSERT INTO notification_events
          (id, routed_key, occurrence_key, kind, source_snapshot, occurred_at,
           accepted_at, inserted_at, updated_at, status)
        VALUES (gen_random_uuid(), 'phase2-fixture', 'phase2-history', 'legacy',
          '{}'::jsonb, now(), now(), now(), now(), 'targeted') RETURNING id::text
        """)

      Repo.query!(
        """
        INSERT INTO notification_deliveries
          (id, event_id, recipient_key, destination_revision, destination_label, kind, status,
           attempt_count, max_attempts, retry_snapshot, accepted_at, inserted_at, updated_at)
        VALUES ($1::text::uuid, $2::text::uuid, gen_random_uuid(), 'email', 'email', 'legacy',
          'accepted', 1, 3, '{}'::jsonb, now(), now(), now())
        """,
        [ref.notification, event]
      )

      Repo.query!(
        """
        INSERT INTO notification_delivery_attempts
          (id, delivery_id, cycle, number, origin, claimed_at, finished_at, outcome)
        VALUES ($1::text::uuid, $2::text::uuid, 1, 1, 'automatic', now(), now(), 'accepted')
        """,
        [ref.notification_attempt, ref.notification]
      )

      Repo.insert!(%Oban.Job{
        args: %{"delivery_id" => ref.notification, "cycle" => 1},
        worker: "Contexla.Platform.Notifications.SendWorker",
        queue: "default",
        state: "available"
      })
    end

    IO.puts(
      "Seeded five legacy webhook histories, old fan-out and delivery jobs, and Phase 2 history when present."
    )

  ["verify"] ->
    {:ok, _} = Application.ensure_all_started(:oban)
    {:ok, _} = Application.ensure_all_started(:bandit)
    {:ok, _} = Application.ensure_all_started(:finch)

    config =
      Keyword.merge(Application.fetch_env!(:contexla, Oban),
        testing: :disabled,
        queues: false,
        plugins: false,
        peer: false
      )

    {:ok, _} = Oban.start_link(config)
    {:ok, _} = Finch.start_link(name: Contexla.Platform.Finch)

    {:ok, _} =
      Bandit.start_link(
        plug: {SharedDeliveryUpgradeReceiver, [key: Base.decode16!(key), receiver: self()]},
        ip: {127, 0, 0, 1},
        port: port
      )

    history = Repo.all(Record.for_resource("webhook_event"))
    5 = length(history)

    for {kind, status, count} <- [
          {:pending, :pending, 0},
          {:retrying, :retrying, 1},
          {:uncertain, :uncertain, 2},
          {:accepted, :accepted, 1},
          {:duplicate, :suppressed, 0}
        ] do
      %Record{status: ^status, attempt_count: ^count} = Repo.get!(Record, ref[kind])
    end

    %{rows: [[5, 0]]} =
      Repo.query!("SELECT count(*), count(error) FROM webhook_deliveries_legacy")

    case Repo.get(Record, ref.notification) do
      %Record{resource_type: "notification_event", status: :accepted} ->
        %Attempt{outcome: :accepted} = Repo.get!(Attempt, ref.notification_attempt)

      nil ->
        :ok
    end

    fan_out = Repo.get_by!(Oban.Job, worker: Oban.Worker.to_string(DispatchWorker))
    results = Task.async_stream([fan_out, fan_out], &DispatchWorker.perform/1, max_concurrency: 2)
    [ok: :ok, ok: :ok] = Enum.to_list(results)
    5 = Repo.aggregate(Record.for_resource("webhook_event"), :count)

    repaired = Engine.repair(Engine.now())
    true = Enum.all?(repaired, &match?({:ok, _}, &1))

    # Two jobs for the same delivery can survive a worker restart. Exercise
    # independent Oban drains against the same durable delivery and cycle.
    {:ok, _} = Engine.enqueue(ref.pending, 1)

    1..2
    |> Task.async_stream(fn _ -> Oban.drain_queue(queue: :default, with_scheduled: true) end)
    |> Enum.each(fn {:ok, %{failure: 0}} -> :ok end)

    received =
      for _ <- 1..2 do
        receive do
          {:accepted, id} -> id
        after
          2_000 -> raise "Missing signed loopback delivery"
        end
      end

    true = Enum.sort(received) == Enum.sort([ref.pending, ref.retrying])

    receive do
      {:accepted, _} -> raise "Unexpected additional dispatch"
    after
      100 -> :ok
    end

    %Record{status: :accepted, attempt_count: 1} = Repo.get!(Record, ref.pending)
    %Record{status: :accepted, attempt_count: 2} = Repo.get!(Record, ref.retrying)
    %Record{status: :uncertain} = Repo.get!(Record, ref.uncertain)
    %Record{status: :suppressed} = Repo.get!(Record, ref.duplicate)

    user = Repo.get_by!(Identity.User, email: "delivery-upgrade@example.invalid")
    ctx = UserContext.for_user(user)
    endpoint = Repo.get_by!(Endpoint, name: "Fixture endpoint")

    {:ok, %{entries: [new, prior]}} =
      Webhooks.list_delivery_attempts(
        ctx,
        endpoint.application_instance_id,
        endpoint.id,
        ref.retrying
      )

    %Attempt{outcome: :accepted, number: 2} = new
    %Attempt{outcome: :transient_failure, number: 1} = prior

    {:ok, %{entries: [unknown, recorded]}} =
      Webhooks.list_delivery_attempts(
        ctx,
        endpoint.application_instance_id,
        endpoint.id,
        ref.uncertain
      )

    %Attempt{outcome: :uncertain, number: 2, transport_status: nil} = unknown
    %Attempt{outcome: :transient_failure, number: 1, transport_status: 503} = recorded
    4 = Repo.aggregate(Run, :count)

    sent = Oban.Worker.to_string(SendWorker)
    true = Repo.exists?(from j in Oban.Job, where: j.worker == ^sent and j.state == "completed")

    decisions =
      1..2
      |> Task.async_stream(fn _ ->
        Webhooks.redeliver(ctx, endpoint.application_instance_id, endpoint.id, ref.uncertain)
      end)
      |> Enum.map(fn {:ok, result} -> result end)

    [{:ok, %Record{cycle: 2}}] = Enum.filter(decisions, &match?({:ok, _}, &1))
    [{:error, :redelivery_unavailable}] = Enum.filter(decisions, &match?({:error, _}, &1))

    %{failure: 0, success: 1} = Oban.drain_queue(queue: :default, with_scheduled: true)
    uncertain_id = ref.uncertain

    receive do
      {:accepted, ^uncertain_id} -> :ok
    after
      2_000 -> raise "Missing explicitly authorized redelivery"
    end

    %Record{status: :accepted, attempt_count: 1, cycle: 2} = Repo.get!(Record, uncertain_id)
    4 = Repo.aggregate(Run, :count)

    IO.puts(
      "Preserved historical IDs and four Runs. Oban accepted two signed automatic deliveries despite duplicate jobs. Uncertain work stayed silent until one of two concurrent manual requests was authorized and delivered."
    )

  _ ->
    raise "Expected seed or verify"
end
