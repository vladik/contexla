defmodule Contexla.Platform.Test.Operations.StatusSummaryTest do
  use Contexla.Platform.Test.Support.DataCase, async: false

  alias Contexla.Platform.Operations
  alias Contexla.Platform.Operations.{Runs, Run}
  alias Contexla.Platform.Applications

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  setup do
    scope = user_scope_fixture()

    {:ok, instance} =
      Applications.create_instance(scope, %{
        "application_id" => "com.contexla.test.application",
        "name" => "Status Summary Instance",
        "config" => %{}
      })

    %{scope: scope, instance: instance}
  end

  test "status_summary/0 returns zero counts on an empty installation", _ do
    assert %{running: 0, completed_24h: 0, failed_24h: 0} = Operations.status_summary()
  end

  test "status_summary/0 counts running operations currently", %{instance: instance} do
    {:ok, run} =
      Runs.insert(%{
        application_instance_id: instance.id,
        application_id: instance.application_id,
        application_version: "1.0.0",
        operation_id: "test.echo",
        status: :running,
        input: %{},
        started_at: DateTime.utc_now(:second)
      })

    summary = Operations.status_summary()
    assert summary.running >= 1

    Runs.update!(run, %{status: :succeeded, completed_at: DateTime.utc_now(:second)})
    summary_after = Operations.status_summary()
    assert summary_after.running == summary.running - 1
    assert summary_after.completed_24h >= 1
  end

  test "status_summary/0 counts succeeded runs completed within 24 hours", %{instance: instance} do
    now = DateTime.utc_now(:second)

    {:ok, run} =
      Runs.insert(%{
        application_instance_id: instance.id,
        application_id: instance.application_id,
        application_version: "1.0.0",
        operation_id: "test.echo",
        status: :running,
        input: %{},
        started_at: now
      })

    Runs.update!(run, %{status: :succeeded, completed_at: now})

    summary = Operations.status_summary()
    assert summary.completed_24h >= 1
  end

  test "status_summary/0 counts failed runs completed within 24 hours", %{instance: instance} do
    now = DateTime.utc_now(:second)

    {:ok, run} =
      Runs.insert(%{
        application_instance_id: instance.id,
        application_id: instance.application_id,
        application_version: "1.0.0",
        operation_id: "test.echo",
        status: :running,
        input: %{},
        started_at: now
      })

    Runs.update!(run, %{status: :failed, completed_at: now})

    summary = Operations.status_summary()
    assert summary.failed_24h >= 1
  end

  test "status_summary/0 excludes terminal runs completed outside 24 hours", %{
    instance: instance
  } do
    old_time = DateTime.add(DateTime.utc_now(:second), -25 * 3600, :second)

    {:ok, run} =
      Runs.insert(%{
        application_instance_id: instance.id,
        application_id: instance.application_id,
        application_version: "1.0.0",
        operation_id: "test.echo",
        status: :running,
        input: %{},
        started_at: old_time
      })

    Runs.update!(run, %{status: :failed, completed_at: old_time})

    # Update completed_at to be outside the 24h window
    Repo.update_all(
      from(r in Run, where: r.id == ^run.id),
      set: [completed_at: old_time]
    )

    summary = Operations.status_summary()
    assert summary.failed_24h == 0
    assert summary.completed_24h == 0
  end
end
