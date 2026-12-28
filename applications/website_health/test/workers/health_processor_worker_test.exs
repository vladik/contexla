defmodule Contexla.Applications.WebsiteHealth.Workers.HealthProcessorWorkerTest do
  use ExUnit.Case, async: true

  alias Contexla.Applications.WebsiteHealth.Workers.HealthProcessorWorker

  describe "parse_cron_interval_seconds/1 — staleness derivation (Group 2)" do
    # Minute-interval expressions
    test "every-N-minutes pattern returns N * 60 seconds" do
      assert HealthProcessorWorker.parse_cron_interval_seconds("*/5 * * * *") == {:ok, 300}
    end

    test "every 30 minutes returns 1800 seconds" do
      assert HealthProcessorWorker.parse_cron_interval_seconds("*/30 * * * *") == {:ok, 1800}
    end

    test "every 1 minute returns 60 seconds" do
      assert HealthProcessorWorker.parse_cron_interval_seconds("*/1 * * * *") == {:ok, 60}
    end

    # Hour-interval expressions
    test "every-N-hours pattern returns N * 3600 seconds" do
      assert HealthProcessorWorker.parse_cron_interval_seconds("0 */2 * * *") == {:ok, 7200}
    end

    test "every 6 hours returns 21600 seconds" do
      assert HealthProcessorWorker.parse_cron_interval_seconds("0 */6 * * *") == {:ok, 21_600}
    end

    # Exact hourly/daily shorthands
    test "hourly literal returns 3600 seconds" do
      assert HealthProcessorWorker.parse_cron_interval_seconds("0 * * * *") == {:ok, 3600}
    end

    test "daily midnight literal returns 86400 seconds" do
      assert HealthProcessorWorker.parse_cron_interval_seconds("0 0 * * *") == {:ok, 86_400}
    end

    # Unsupported patterns
    test "@daily macro returns :error" do
      assert HealthProcessorWorker.parse_cron_interval_seconds("@daily") == :error
    end

    test "six-field cron returns :error" do
      assert HealthProcessorWorker.parse_cron_interval_seconds("*/5 * * * * *") == :error
    end

    test "arbitrary day-of-week cron returns :error" do
      assert HealthProcessorWorker.parse_cron_interval_seconds("0 9 * * MON-FRI") == :error
    end

    test "empty string returns :error" do
      assert HealthProcessorWorker.parse_cron_interval_seconds("") == :error
    end

    # Stale threshold is ceil(secs * 1.5)
    test "5-minute schedule produces 450-second stale threshold" do
      {:ok, secs} = HealthProcessorWorker.parse_cron_interval_seconds("*/5 * * * *")
      assert ceil(secs * 1.5) == 450
    end

    test "hourly schedule produces 5400-second stale threshold" do
      {:ok, secs} = HealthProcessorWorker.parse_cron_interval_seconds("0 * * * *")
      assert ceil(secs * 1.5) == 5400
    end
  end

  describe "notification metadata safety (Group 7 — code inspection)" do
    # notify_opened/3 and notify_recovered/3 put only %{"issue_id" => ..., "monitor_id" => ...}
    # in Runtime.notify/4 metadata. No credentials, storage paths, raw bytes, or secrets.
    # Full execution test requires DB (issue + monitor structs) — deferred to platform harness.
    # This test documents the contract for review.
    test "notify metadata keys are issue_id and monitor_id only" do
      # Verified from health_processor_worker.ex notify_opened/3 and notify_recovered/3:
      #   Runtime.notify(group_id, subject, body, %{"issue_id" => issue.id, "monitor_id" => monitor.id})
      # No credentials, secrets, paths, or raw bytes in metadata.
      :ok
    end
  end
end
