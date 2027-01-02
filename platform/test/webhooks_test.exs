defmodule Contexla.Platform.WebhooksTest do
  @moduledoc """
  Regression tests for webhook endpoint creation.

  Verifies that the real endpoint URL and signing secret are stored exclusively
  in the Secrets domain. The Endpoint schema no longer exposes url or
  signing_secret fields — those columns are pending Phase 6 cleanup.
  """

  use Contexla.Platform.Test.Support.DataCase, async: true

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Platform.{Applications, Identity, Operations, Secrets, Webhooks}
  alias Contexla.Platform.Delivery.{Engine, Record, SendWorker}
  alias Contexla.Platform.Operations.Run
  alias Contexla.Platform.Webhooks.{Deliveries, DispatchWorker}

  defmodule Receiver do
    @behaviour Plug
    def init(options), do: options

    def call(conn, options) do
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(options[:test], {:webhook, Map.new(conn.req_headers), body})
      Plug.Conn.send_resp(conn, Agent.get(options[:status], & &1), "private upstream fixture")
    end
  end

  defp admin_ctx, do: user_context_fixture(admin_fixture())

  defp create_instance(ctx) do
    {:ok, instance} =
      Applications.create_instance(ctx, %{
        "application_id" => "com.contexla.test.application",
        "name" => "Webhook Test Instance #{System.unique_integer([:positive])}",
        "config" => %{}
      })

    instance
  end

  describe "create_endpoint/3" do
    test "url is not stored in the endpoint struct" do
      ctx = admin_ctx()
      instance = create_instance(ctx)

      {:ok, _raw_secret, endpoint} =
        Webhooks.create_endpoint(ctx, instance.id, %{
          "url" => "https://my-server.example.com/hooks/receive",
          "events" => ["operation.completed"]
        })

      # url is not a schema field — the struct must not expose it at all
      refute Map.has_key?(endpoint, :url)
    end

    test "real URL is resolvable from the Secrets domain" do
      ctx = admin_ctx()
      instance = create_instance(ctx)
      real_url = "https://my-server.example.com/hooks/receive"

      {:ok, _raw_secret, endpoint} =
        Webhooks.create_endpoint(ctx, instance.id, %{
          "url" => real_url,
          "events" => ["operation.completed"]
        })

      assert {:ok, url_payload, _} =
               Secrets.resolve_for_use("webhook_endpoint", endpoint.id, "url")

      assert url_payload["url"] == real_url
    end

    test "signing secret is resolvable from the Secrets domain and matches returned raw secret" do
      ctx = admin_ctx()
      instance = create_instance(ctx)

      {:ok, raw_secret, endpoint} =
        Webhooks.create_endpoint(ctx, instance.id, %{
          "url" => "https://sink.example.com/hook",
          "events" => ["operation.failed"]
        })

      assert {:ok, signing_payload, _} =
               Secrets.resolve_for_use("webhook_endpoint", endpoint.id, "signing_secret")

      assert signing_payload["secret"] == raw_secret
    end

    test "signing_prefix in the row matches the first 8 chars of the raw secret" do
      ctx = admin_ctx()
      instance = create_instance(ctx)

      {:ok, raw_secret, endpoint} =
        Webhooks.create_endpoint(ctx, instance.id, %{
          "url" => "https://sink.example.com/hook",
          "events" => ["operation.completed"]
        })

      assert endpoint.signing_prefix == String.slice(raw_secret, 0, 8)
    end

    test "endpoint is listed after creation" do
      ctx = admin_ctx()
      instance = create_instance(ctx)

      {:ok, _raw_secret, endpoint} =
        Webhooks.create_endpoint(ctx, instance.id, %{
          "url" => "https://sink.example.com/hook",
          "events" => ["operation.completed"]
        })

      assert [listed] = Webhooks.list_endpoints(instance.id)
      assert listed.id == endpoint.id
    end
  end

  test "Operations and outbound Webhooks use shared jobs and preserve an immutable signed envelope" do
    ctx = admin_ctx()
    instance = create_instance(ctx)
    {url, response} = receiver(503)

    assert {:ok, key, endpoint} =
             Webhooks.create_endpoint(ctx, instance.id, %{
               "url" => url,
               "events" => ["operation.completed"]
             })

    {:ok, _, run} = Operations.invoke(ctx, instance.id, "test.echo", %{"message" => "example"})
    fan_out = Repo.get_by!(Oban.Job, worker: Oban.Worker.to_string(DispatchWorker))
    assert :ok = DispatchWorker.perform(fan_out)
    assert :ok = DispatchWorker.perform(fan_out)

    assert {:ok, %{entries: [%Record{} = delivery]}} =
             Webhooks.list_deliveries(ctx, instance.id, endpoint.id)

    assert delivery.resource_type == "webhook_event"
    assert delivery.destination_id == endpoint.id
    assert delivery.correlation_id == run.id
    assert delivery.status == :pending
    refute Map.has_key?(delivery, :application_instance_id)
    job = Repo.get_by!(Oban.Job, worker: Oban.Worker.to_string(SendWorker))
    assert job.args == %{"delivery_id" => delivery.id, "cycle" => 1}
    assert {:error, :delivery_transient_failure} = SendWorker.perform(job)

    assert_receive {:webhook, headers, body}, 2_000
    assert headers["x-contexla-event"] == "operation.completed"
    assert headers["x-contexla-delivery-id"] == delivery.id
    assert headers["x-contexla-signature"] == signature(key, body)

    assert Jason.decode!(body) == %{
             "event" => "operation.completed",
             "delivery_id" => delivery.id,
             "operation_run_id" => run.id,
             "timestamp" => DateTime.to_iso8601(run.completed_at)
           }

    assert %Run{status: :succeeded} = Repo.get!(Run, run.id)
    assert Repo.aggregate(Run, :count) == 1

    assert {:ok, _} =
             Secrets.replace_for_slot(ctx, "webhook_endpoint", endpoint.id, "signing_secret", %{
               "secret" => String.duplicate("12", 32)
             })

    Agent.update(response, fn _ -> 204 end)
    ready(delivery.id)

    assert :ok = SendWorker.perform(job)
    assert_receive {:webhook, retry, ^body}, 2_000
    assert retry["x-contexla-signature"] == signature(String.duplicate("12", 32), body)
    assert :ok = SendWorker.perform(job)
    refute_receive {:webhook, _, _}, 100

    assert {:ok, %{entries: [accepted], next_cursor: cursor}} =
             Webhooks.list_delivery_attempts(ctx, instance.id, endpoint.id, delivery.id, limit: 1)

    assert accepted.outcome == :accepted
    assert accepted.transport_status == 204

    assert {:ok, %{entries: [failed], next_cursor: nil}} =
             Webhooks.list_delivery_attempts(ctx, instance.id, endpoint.id, delivery.id,
               limit: 1,
               after: cursor
             )

    assert failed.outcome == :transient_failure
    assert failed.transport_status == 503
    refute inspect(failed) =~ "private upstream fixture"
    refute inspect(delivery) =~ url

    assert {:error, :redelivery_unavailable} =
             Webhooks.redeliver(ctx, instance.id, endpoint.id, delivery.id)
  end

  test "scoped history, permanent failure, manual cycle and current authorization" do
    ctx = admin_ctx()
    instance = create_instance(ctx)
    other_instance = create_instance(ctx)
    {url, response} = receiver(400)

    {:ok, _, endpoint} =
      Webhooks.create_endpoint(ctx, instance.id, %{
        "url" => url,
        "events" => ["operation.completed"]
      })

    {:ok, _, run} = Operations.invoke(ctx, instance.id, "test.echo", %{"message" => "example"})

    assert :ok =
             DispatchWorker.perform(
               Repo.get_by!(Oban.Job, worker: Oban.Worker.to_string(DispatchWorker))
             )

    record = Repo.one!(Record)
    job = Repo.get_by!(Oban.Job, worker: Oban.Worker.to_string(SendWorker))
    assert :ok = SendWorker.perform(job)
    assert_receive {:webhook, _, body}, 2_000
    assert %Record{status: :failed, attempt_count: 1} = Repo.get!(Record, record.id)

    assert {:error, :not_found} = Webhooks.list_deliveries(ctx, other_instance.id, endpoint.id)

    assert {:error, :not_found} =
             Webhooks.redeliver(ctx, other_instance.id, endpoint.id, record.id)

    operator = user_context_fixture(user_fixture())
    assert {:ok, %{entries: [_]}} = Webhooks.list_deliveries(operator, instance.id, endpoint.id)

    assert {:ok, %Record{cycle: 2, id: id}} =
             Webhooks.redeliver(operator, instance.id, endpoint.id, record.id)

    assert id == record.id

    assert {:error, :redelivery_unavailable} =
             Webhooks.redeliver(ctx, instance.id, endpoint.id, record.id)

    Agent.update(response, fn _ -> 204 end)
    assert :ok = SendWorker.perform(%{job | args: %{"delivery_id" => id, "cycle" => 2}})
    assert_receive {:webhook, _, ^body}, 2_000
    assert %Run{status: :succeeded} = Repo.get!(Run, run.id)

    assert {:ok, %{entries: [%{cycle: 2, origin: :manual, actor_user_id: actor}, %{cycle: 1}]}} =
             Webhooks.list_delivery_attempts(ctx, instance.id, endpoint.id, id)

    assert actor == operator.user.id
    assert {:ok, _} = Identity.deactivate_user(operator.user)
    assert {:error, :not_found} = Webhooks.list_deliveries(operator, instance.id, endpoint.id)
    assert {:error, :not_found} = Webhooks.redeliver(operator, instance.id, endpoint.id, id)
  end

  test "retention preserves unfinished work and an address change cannot replay an occurrence" do
    ctx = admin_ctx()
    instance = create_instance(ctx)
    {url, _} = receiver(204)

    {:ok, _, endpoint} =
      Webhooks.create_endpoint(ctx, instance.id, %{
        "url" => url,
        "events" => ["operation.completed"]
      })

    {:ok, _, _} = Operations.invoke(ctx, instance.id, "test.echo", %{"message" => "example"})
    fan_out = Repo.get_by!(Oban.Job, worker: Oban.Worker.to_string(DispatchWorker))
    assert :ok = DispatchWorker.perform(fan_out)
    record = Repo.one!(Record)

    assert {0, _} = Deliveries.prune(30, DateTime.add(Engine.now(), 31, :day))

    {:ok, _} =
      Secrets.replace_for_slot(ctx, "webhook_endpoint", endpoint.id, "url", %{
        "url" => url <> "/new"
      })

    assert :ok = DispatchWorker.perform(fan_out)
    assert [^record] = Repo.all(Record)

    assert :ok =
             SendWorker.perform(Repo.get_by!(Oban.Job, worker: Oban.Worker.to_string(SendWorker)))

    assert %Record{status: :suppressed, last_reason: "destination_changed"} =
             Repo.get!(Record, record.id)

    refute_receive {:webhook, _, _}, 100

    assert {1, _} = Deliveries.prune(30, DateTime.add(Engine.now(), 31, :day))
  end

  test "failed queue insertion does not roll back or repeat the originating Operation" do
    ctx = admin_ctx()
    instance = create_instance(ctx)

    Repo.query!("""
    ALTER TABLE oban_jobs ADD CONSTRAINT reject_webhook_fanout
      CHECK (worker <> 'Contexla.Platform.Webhooks.DispatchWorker')
    """)

    assert {:ok, %{"echo" => "example"}, run} =
             Operations.invoke(ctx, instance.id, "test.echo", %{"message" => "example"})

    assert %Run{status: :succeeded} = Repo.get!(Run, run.id)
    assert Repo.aggregate(Run, :count) == 1
    refute Repo.exists?(Oban.Job)
  end

  test "per-destination queue failure rolls back the entire fan-out and can be retried" do
    ctx = admin_ctx()
    instance = create_instance(ctx)

    for n <- 1..2 do
      {:ok, _, _} =
        Webhooks.create_endpoint(ctx, instance.id, %{
          "url" => "http://127.0.0.1:1/endpoint/#{n}",
          "events" => ["operation.completed"]
        })
    end

    assert {:ok, _, run} =
             Operations.invoke(ctx, instance.id, "test.echo", %{"message" => "example"})

    job = Repo.get_by!(Oban.Job, worker: Oban.Worker.to_string(DispatchWorker))

    Repo.query!("""
    ALTER TABLE oban_jobs ADD CONSTRAINT reject_webhook_delivery
      CHECK (worker <> 'Contexla.Platform.Delivery.SendWorker')
    """)

    assert {:error, :webhook_fan_out_failed} = DispatchWorker.perform(job)
    refute Repo.exists?(Record)
    assert %Run{status: :succeeded} = Repo.get!(Run, run.id)

    Repo.query!("ALTER TABLE oban_jobs DROP CONSTRAINT reject_webhook_delivery")
    assert :ok = DispatchWorker.perform(job)
    assert Repo.aggregate(Record, :count) == 2
    assert Repo.aggregate(Run, :count) == 1
  end

  defp signature(key, body) do
    bytes = Base.decode16!(key, case: :lower)
    "sha256=" <> (:crypto.mac(:hmac, :sha256, bytes, body) |> Base.encode16(case: :lower))
  end

  defp ready(delivery_id) do
    from(d in Record, where: d.id == ^delivery_id)
    |> Repo.update_all(set: [next_attempt_at: DateTime.add(Engine.now(), -1, :second)])
  end

  defp receiver(status) do
    {:ok, status} = Agent.start_link(fn -> status end)

    server =
      start_supervised!(
        {Bandit,
         plug: {Receiver, [test: self(), status: status]},
         scheme: :http,
         ip: {127, 0, 0, 1},
         port: 0}
      )

    {:ok, {{127, 0, 0, 1}, port}} = ThousandIsland.listener_info(server)
    {"http://127.0.0.1:#{port}/hook", status}
  end
end
