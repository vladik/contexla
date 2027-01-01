defmodule Contexla.Applications.WebsiteHealth.Test.ViewsIntegrationTest do
  use ExUnit.Case, async: false

  alias Contexla.Applications.WebsiteHealth.Package

  defmodule Repo do
    use Ecto.Repo, otp_app: :contexla_website_health, adapter: Ecto.Adapters.Postgres
  end

  @moduletag :postgres

  setup_all do
    start_supervised!(
      {Repo,
       url: System.fetch_env!("CONTEXLA_PACKAGE_TEST_DATABASE_URL"),
       pool: Ecto.Adapters.SQL.Sandbox,
       log: false}
    )

    assert :ok = Package.migrate_install(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)

    previous = Application.get_env(:contexla_application_sdk, :services)
    Application.put_env(:contexla_application_sdk, :services, %{repo: Repo})

    on_exit(fn ->
      if previous,
        do: Application.put_env(:contexla_application_sdk, :services, previous),
        else: Application.delete_env(:contexla_application_sdk, :services)
    end)
  end

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
  end

  alias Contexla.Applications.WebsiteHealth.{Monitors, Reports}
  alias Contexla.Applications.WebsiteHealth.Web.Views.{StatusPage, HealthDashboard}

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  defp create_monitor(instance_id, name \\ "Test Monitor") do
    {:ok, monitor} =
      Monitors.create(instance_id, %{
        "name" => name,
        "base_url" => "https://example.com",
        "connection_id" => "conn-#{System.unique_integer([:positive])}"
      })

    monitor
  end

  defp insert_check_result(attrs) do
    defaults = %{
      id: Ecto.UUID.dump!(Ecto.UUID.generate()),
      instance_id: Ecto.UUID.dump!(Ecto.UUID.generate()),
      checked_at: DateTime.utc_now(:second),
      operation: "browser_check",
      health_verdict: "healthy",
      response_time_ms: 200,
      inserted_at: DateTime.utc_now(:second)
    }

    row =
      Map.merge(defaults, attrs)
      |> then(fn m ->
        # Binary-encode UUIDs if they were given as strings
        m
        |> maybe_encode_uuid(:id)
        |> maybe_encode_uuid(:monitor_id)
        |> maybe_encode_uuid(:page_id)
        |> maybe_encode_uuid(:instance_id)
      end)

    Repo.insert_all("check_results", [row], prefix: "contexla_website_health")
  end

  defp maybe_encode_uuid(m, key) do
    case Map.get(m, key) do
      s when is_binary(s) and byte_size(s) == 36 -> Map.put(m, key, Ecto.UUID.dump!(s))
      _ -> m
    end
  end

  defp insert_check_result_for(monitor, verdict, opts \\ []) do
    insert_check_result(%{
      monitor_id: Ecto.UUID.dump!(monitor.id),
      instance_id: Ecto.UUID.dump!(monitor.instance_id),
      health_verdict: to_string(verdict),
      response_time_ms: Keyword.get(opts, :response_time_ms, 300),
      operation: Keyword.get(opts, :operation, "browser_check"),
      checked_at: Keyword.get(opts, :checked_at, DateTime.utc_now(:second))
    })
  end

  defp rand_instance_id, do: Ecto.UUID.generate()

  # ---------------------------------------------------------------------------
  # StatusPage.validate_config/3
  # ---------------------------------------------------------------------------

  describe "StatusPage.validate_config/3 — with real monitor ownership" do
    test "accepts a monitor that belongs to the instance" do
      iid = rand_instance_id()
      monitor = create_monitor(iid)

      config = %{
        "monitor_ids" => [monitor.id],
        "period_hours" => 24,
        "public_labels" => %{monitor.id => "My Site"}
      }

      assert {:ok, norm} = StatusPage.validate_config(iid, config, :public)
      assert norm["monitor_ids"] == [monitor.id]
    end

    test "rejects a monitor that belongs to a different instance" do
      iid_a = rand_instance_id()
      iid_b = rand_instance_id()
      monitor = create_monitor(iid_a)

      config = %{"monitor_ids" => [monitor.id], "period_hours" => 24}
      assert {:error, msg} = StatusPage.validate_config(iid_b, config, :authenticated)
      assert msg =~ "not found"
    end

    test "rejects period_hours outside allowed set" do
      iid = rand_instance_id()
      config = %{"monitor_ids" => [Ecto.UUID.generate()], "period_hours" => 48}
      assert {:error, msg} = StatusPage.validate_config(iid, config, :authenticated)
      assert msg =~ "period_hours"
    end

    test "rejects monitor_ids count above limit" do
      iid = rand_instance_id()
      ids = for _ <- 1..21, do: Ecto.UUID.generate()
      config = %{"monitor_ids" => ids, "period_hours" => 24}
      assert {:error, msg} = StatusPage.validate_config(iid, config, :authenticated)
      assert msg =~ "exceed"
    end
  end

  # ---------------------------------------------------------------------------
  # HealthDashboard.validate_config/3
  # ---------------------------------------------------------------------------

  describe "HealthDashboard.validate_config/3 — with real monitor ownership" do
    test "accepts a monitor that belongs to the instance" do
      iid = rand_instance_id()
      monitor = create_monitor(iid)

      config = %{"monitor_ids" => [monitor.id], "period_hours" => 24}
      assert {:ok, norm} = HealthDashboard.validate_config(iid, config, :authenticated)
      assert norm["monitor_ids"] == [monitor.id]
    end

    test "rejects a foreign monitor" do
      iid = rand_instance_id()
      other_iid = rand_instance_id()
      monitor = create_monitor(other_iid)

      config = %{"monitor_ids" => [monitor.id], "period_hours" => 24}
      assert {:error, _} = HealthDashboard.validate_config(iid, config, :authenticated)
    end

    test "rejects period_hours outside allowed set" do
      config = %{"monitor_ids" => [Ecto.UUID.generate()], "period_hours" => 48}

      assert {:error, msg} =
               HealthDashboard.validate_config(rand_instance_id(), config, :authenticated)

      assert msg =~ "period_hours"
    end

    test "rejects monitor count above limit" do
      ids = for _ <- 1..21, do: Ecto.UUID.generate()
      config = %{"monitor_ids" => ids, "period_hours" => 24}

      assert {:error, msg} =
               HealthDashboard.validate_config(rand_instance_id(), config, :authenticated)

      assert msg =~ "exceed"
    end
  end

  # ---------------------------------------------------------------------------
  # StatusPage.load_data/3
  # ---------------------------------------------------------------------------

  describe "StatusPage.load_data/3 — with real check results" do
    test "returns compact history from real check results" do
      iid = rand_instance_id()
      monitor = create_monitor(iid)
      insert_check_result_for(monitor, :healthy)
      insert_check_result_for(monitor, :failed)

      config = %{
        "monitor_ids" => [monitor.id],
        "period_hours" => 24
      }

      assert {:ok, data} = StatusPage.load_data(iid, config, :authenticated)
      assert length(data.monitors) == 1
      [m] = data.monitors
      assert length(m.history) == 20
      # At least one bucket should be non-unknown given the inserted results
      assert Enum.any?(m.history, &(&1.status != :unknown))
    end

    test "public access_mode uses public_labels" do
      iid = rand_instance_id()
      monitor = create_monitor(iid, "Internal Name")

      config = %{
        "monitor_ids" => [monitor.id],
        "period_hours" => 24,
        "public_labels" => %{monitor.id => "Customer Label"}
      }

      assert {:ok, data} = StatusPage.load_data(iid, config, :public)
      [m] = data.monitors
      assert m.label == "Customer Label"
    end

    test "public access_mode fails closed when public label is missing" do
      iid = rand_instance_id()
      monitor = create_monitor(iid)

      config = %{
        "monitor_ids" => [monitor.id],
        "period_hours" => 24,
        "public_labels" => %{}
      }

      assert {:error, :config_incomplete} = StatusPage.load_data(iid, config, :public)
    end

    test "authenticated access_mode uses monitor name as label" do
      iid = rand_instance_id()
      monitor = create_monitor(iid, "My Monitor")

      config = %{"monitor_ids" => [monitor.id], "period_hours" => 24}
      assert {:ok, data} = StatusPage.load_data(iid, config, :authenticated)
      [m] = data.monitors
      assert m.label == "My Monitor"
    end

    test "returns :monitors_unavailable when monitor_id does not belong to instance" do
      iid_a = rand_instance_id()
      iid_b = rand_instance_id()
      monitor = create_monitor(iid_a)

      config = %{"monitor_ids" => [monitor.id], "period_hours" => 24}
      assert {:error, :monitors_unavailable} = StatusPage.load_data(iid_b, config, :authenticated)
    end

    test "overall status is :unknown when there are no check results" do
      iid = rand_instance_id()
      monitor = create_monitor(iid)

      config = %{"monitor_ids" => [monitor.id], "period_hours" => 24}
      assert {:ok, data} = StatusPage.load_data(iid, config, :authenticated)
      assert data.overall_status == :unknown
    end

    test "data projection does not include internal connection details" do
      iid = rand_instance_id()
      monitor = create_monitor(iid)

      config = %{"monitor_ids" => [monitor.id], "period_hours" => 24}
      assert {:ok, data} = StatusPage.load_data(iid, config, :authenticated)

      data_str = inspect(data)
      refute data_str =~ "connection_id"
      refute data_str =~ "base_url"
      refute data_str =~ "evidence"
    end
  end

  # ---------------------------------------------------------------------------
  # HealthDashboard.load_data/3
  # ---------------------------------------------------------------------------

  describe "HealthDashboard.load_data/3 — with real check results" do
    test "returns availability and avg response time from real data" do
      iid = rand_instance_id()
      monitor = create_monitor(iid)
      # 3 healthy, 1 failed = 75% availability
      insert_check_result_for(monitor, :healthy, response_time_ms: 100)
      insert_check_result_for(monitor, :healthy, response_time_ms: 200)
      insert_check_result_for(monitor, :healthy, response_time_ms: 300)
      insert_check_result_for(monitor, :failed, response_time_ms: 500)

      config = %{"monitor_ids" => [monitor.id], "period_hours" => 24}
      assert {:ok, data} = HealthDashboard.load_data(iid, config, :authenticated)
      [m] = data.monitors
      assert m.availability_pct == 75
      assert is_integer(m.response_time_avg_ms)
    end

    test "overall status is :unknown when no check results exist" do
      iid = rand_instance_id()
      monitor = create_monitor(iid)

      config = %{"monitor_ids" => [monitor.id], "period_hours" => 24}
      assert {:ok, data} = HealthDashboard.load_data(iid, config, :authenticated)
      # With no results, the monitor's health_state is nil → :unknown
      assert data.all_healthy == false
    end

    test "all_healthy is true only when every monitor is :healthy" do
      iid = rand_instance_id()
      m1 = create_monitor(iid, "Alpha")
      m2 = create_monitor(iid, "Beta")

      # Only m1 has health_state set
      Monitors.update(m1, %{"health_state" => "healthy"})
      Monitors.update(m2, %{"health_state" => "healthy"})

      config = %{"monitor_ids" => [m1.id, m2.id], "period_hours" => 24}
      assert {:ok, data} = HealthDashboard.load_data(iid, config, :authenticated)
      assert data.all_healthy == true
    end

    test "all_healthy is false when one monitor is unknown and one is healthy" do
      iid = rand_instance_id()
      m1 = create_monitor(iid, "Healthy One")
      m2 = create_monitor(iid, "Unknown One")

      Monitors.update(m1, %{"health_state" => "healthy"})
      # m2 health_state is nil → :unknown

      config = %{"monitor_ids" => [m1.id, m2.id], "period_hours" => 24}
      assert {:ok, data} = HealthDashboard.load_data(iid, config, :authenticated)
      assert data.all_healthy == false
    end

    test "returns :monitors_unavailable when monitor_id does not belong to instance" do
      iid_a = rand_instance_id()
      iid_b = rand_instance_id()
      monitor = create_monitor(iid_a)

      config = %{"monitor_ids" => [monitor.id], "period_hours" => 24}

      assert {:error, :monitors_unavailable} =
               HealthDashboard.load_data(iid_b, config, :authenticated)
    end

    test "data projection does not include internal connection details" do
      iid = rand_instance_id()
      monitor = create_monitor(iid)

      config = %{"monitor_ids" => [monitor.id], "period_hours" => 24}
      assert {:ok, data} = HealthDashboard.load_data(iid, config, :authenticated)

      data_str = inspect(data)
      refute data_str =~ "connection_id"
      refute data_str =~ "base_url"
      refute data_str =~ "evidence"
    end
  end

  # ---------------------------------------------------------------------------
  # Reports.compact_history/2 — SQL aggregation verified
  # ---------------------------------------------------------------------------

  describe "Reports.compact_history/2 — SQL aggregation" do
    test "returns 20 buckets for a 24h period" do
      iid = rand_instance_id()
      monitor = create_monitor(iid)

      result = Reports.compact_history(monitor.id, hours: 24, buckets: 20)
      assert length(result) == 20
      assert Enum.all?(result, &match?(%{bucket_start: _, status: _}, &1))
    end

    test "bucket containing only unknown verdicts resolves to :unknown (not :healthy)" do
      iid = rand_instance_id()
      monitor = create_monitor(iid)

      # Insert a check result with :unknown verdict inside the window
      insert_check_result_for(monitor, :unknown)

      result = Reports.compact_history(monitor.id, hours: 24, buckets: 20)
      # The bucket covering 'now' should be :unknown (not :healthy)
      latest_bucket = Enum.max_by(result, & &1.bucket_start, DateTime)
      assert latest_bucket.status == :unknown
    end

    test "bucket with a failed result resolves to :failed" do
      iid = rand_instance_id()
      monitor = create_monitor(iid)

      insert_check_result_for(monitor, :healthy)
      insert_check_result_for(monitor, :failed)

      result = Reports.compact_history(monitor.id, hours: 24, buckets: 20)
      # Both results land in the most-recent bucket; failed wins
      latest = Enum.max_by(result, & &1.bucket_start, DateTime)
      assert latest.status == :failed
    end

    test "empty buckets resolve to :unknown" do
      iid = rand_instance_id()
      monitor = create_monitor(iid)
      # No check results inserted

      result = Reports.compact_history(monitor.id, hours: 24, buckets: 20)
      assert Enum.all?(result, &(&1.status == :unknown))
    end
  end
end
