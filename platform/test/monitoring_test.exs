defmodule Contexla.Platform.Test.MonitoringTest do
  use Contexla.Platform.Test.Support.DataCase, async: false

  alias Contexla.Platform.Identity.UserContext
  alias Contexla.Platform.System.Monitoring

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  test "returns a bounded operational snapshot to an administrator" do
    admin = admin_fixture()

    {:ok, job} =
      %{support_reference: "visible-only-in-job-args"}
      |> Oban.Job.new(worker: "Contexla.TestWorker", queue: :application_runs)
      |> Oban.insert()

    assert {:ok, snapshot} = Monitoring.snapshot(UserContext.for_user(admin))
    assert snapshot.diagnostics.status == :ok
    assert is_list(snapshot.operation_runs)
    assert is_list(snapshot.audit_entries)

    assert operational_job = Enum.find(snapshot.jobs, &(&1.id == job.id))
    refute Map.has_key?(operational_job, :args)
    refute Map.has_key?(operational_job, :errors)
  end

  test "refuses a regular user" do
    assert {:error, :forbidden} = Monitoring.snapshot(UserContext.for_user(user_fixture()))
  end
end
