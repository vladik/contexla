defmodule Contexla.Applications.WebsiteHealth.Workers.EndpointCheckWorkerTest do
  use ExUnit.Case, async: true

  alias Contexla.Applications.WebsiteHealth.Workers.EndpointCheckWorker

  describe "interpret_result/2 — http_check" do
    test "2xx status is healthy with response time" do
      assert {:healthy, 150, nil} =
               EndpointCheckWorker.interpret_result(
                 "http_check",
                 {:ok, %{"status_code" => 200, "response_time_ms" => 150}}
               )
    end

    test "4xx status is failed" do
      {verdict, nil, msg} =
        EndpointCheckWorker.interpret_result("http_check", {:ok, %{"status_code" => 404}})

      assert verdict == :failed
      assert msg =~ "404"
    end

    test "5xx status is failed" do
      {verdict, nil, _} =
        EndpointCheckWorker.interpret_result("http_check", {:ok, %{"status_code" => 503}})

      assert verdict == :failed
    end

    test "301 redirect status is failed (not in 2xx)" do
      {verdict, nil, _} =
        EndpointCheckWorker.interpret_result("http_check", {:ok, %{"status_code" => 301}})

      assert verdict == :failed
    end
  end

  describe "interpret_result/2 — inspect_certificate (Fix G: informational, verdict recorded but no health state)" do
    test "certificate with >30 days is healthy" do
      assert {:healthy, nil, nil} =
               EndpointCheckWorker.interpret_result(
                 "inspect_certificate",
                 {:ok, %{"days_until_expiry" => 90}}
               )
    end

    test "certificate expiring in ≤30 days is degraded" do
      assert {:degraded, nil, nil} =
               EndpointCheckWorker.interpret_result(
                 "inspect_certificate",
                 {:ok, %{"days_until_expiry" => 15}}
               )
    end

    test "certificate expiring in ≤7 days is failed" do
      assert {:failed, nil, nil} =
               EndpointCheckWorker.interpret_result(
                 "inspect_certificate",
                 {:ok, %{"days_until_expiry" => 3}}
               )
    end

    test "exactly 30 days is degraded (boundary)" do
      assert {:degraded, nil, nil} =
               EndpointCheckWorker.interpret_result(
                 "inspect_certificate",
                 {:ok, %{"days_until_expiry" => 30}}
               )
    end

    test "exactly 7 days is failed (boundary)" do
      assert {:failed, nil, nil} =
               EndpointCheckWorker.interpret_result(
                 "inspect_certificate",
                 {:ok, %{"days_until_expiry" => 7}}
               )
    end
  end

  describe "interpret_result/2 — resolve_dns (Fix G: informational)" do
    test "records present is healthy" do
      assert {:healthy, nil, nil} =
               EndpointCheckWorker.interpret_result("resolve_dns", {:ok, %{"count" => 2}})
    end

    test "no records (count=0) is failed" do
      assert {:failed, nil, "No DNS records found"} =
               EndpointCheckWorker.interpret_result("resolve_dns", {:ok, %{"count" => 0}})
    end
  end

  describe "interpret_result/2 — error cases" do
    test "timed_out returns :unknown with timeout message" do
      assert {:unknown, nil, "check_timeout"} =
               EndpointCheckWorker.interpret_result("http_check", {:error, :timed_out})
    end

    test "cancelled returns :unknown with cancelled message" do
      assert {:unknown, nil, "check_cancelled"} =
               EndpointCheckWorker.interpret_result("http_check", {:error, :cancelled})
    end

    test "generic error returns :unknown with reason string" do
      assert {:unknown, nil, "some_error"} =
               EndpointCheckWorker.interpret_result("http_check", {:error, :some_error})
    end

    test "unknown operation with ok result returns :healthy" do
      assert {:healthy, nil, nil} =
               EndpointCheckWorker.interpret_result("unknown_op", {:ok, %{"anything" => true}})
    end
  end
end
