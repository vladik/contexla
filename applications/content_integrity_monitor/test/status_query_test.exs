defmodule Contexla.Applications.ContentIntegrityMonitor.Test.StatusQueryTest do
  use ExUnit.Case, async: false

  alias Contexla.Applications.Sdk.Instance
  alias Contexla.Applications.ContentIntegrityMonitor.Package

  defmodule TestRepo do
    use Ecto.Repo, otp_app: :content_integrity_monitor, adapter: Ecto.Adapters.Postgres
  end

  @moduletag :postgres

  setup_all do
    start_supervised!(
      {TestRepo,
       url: System.fetch_env!("CONTEXLA_PACKAGE_TEST_DATABASE_URL"),
       pool: Ecto.Adapters.SQL.Sandbox,
       log: false}
    )

    assert :ok = Package.migrate_install(TestRepo)
    Ecto.Adapters.SQL.Sandbox.mode(TestRepo, :manual)

    previous = Application.get_env(:contexla_application_sdk, :services)
    Application.put_env(:contexla_application_sdk, :services, %{repo: TestRepo})

    on_exit(fn ->
      if previous,
        do: Application.put_env(:contexla_application_sdk, :services, previous),
        else: Application.delete_env(:contexla_application_sdk, :services)
    end)
  end

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(TestRepo)
  end

  defp instance do
    definition = Package.definition()

    %Instance{
      id: Ecto.UUID.generate(),
      application_id: definition.id,
      application_version: definition.version,
      name: "Fixture",
      config: %{},
      actor_id: Ecto.UUID.generate()
    }
  end

  alias Contexla.Applications.ContentIntegrityMonitor.{Fact, Issue, Monitor, Run, Source}

  test "counts only unresolved issues for non-archived monitors and returns the latest stored Run" do
    selected = instance()
    other = instance()
    empty = instance()
    active = monitor(selected, :active)
    archived = monitor(selected, :archived)
    unrelated = monitor(other, :active)
    record_issues(active, [:open, :acknowledged, :resolved])
    record_issues(archived, [:open])
    record_issues(unrelated, [:open])
    record_run(active, ~U[2026-12-31 22:00:00Z])
    latest = record_run(active, ~U[2026-12-31 22:00:01Z])
    record_run(unrelated, ~U[2026-12-31 22:00:02Z])
    before = {TestRepo.all(Monitor), TestRepo.all(Issue), TestRepo.all(Run)}

    assert {:ok, status} = Package.execute_operation("integrity.get_status", selected, %{})

    assert status == %{
             "instance_id" => selected.id,
             "monitor_count" => 1,
             "open_issue_count" => 2,
             "last_run" => %{
               "id" => latest.id,
               "monitor_id" => active.id,
               "status" => "failed",
               "inserted_at" => latest.inserted_at
             }
           }

    assert {:ok, %{"open_issue_count" => 1}} =
             Package.execute_operation("integrity.get_status", other, %{})

    assert {:ok, %{"monitor_count" => 0, "open_issue_count" => 0, "last_run" => nil}} =
             Package.execute_operation("integrity.get_status", empty, %{})

    assert {TestRepo.all(Monitor), TestRepo.all(Issue), TestRepo.all(Run)} == before
  end

  test "demo setup persists a monitor and safely returns it on repeat" do
    instance = instance()

    assert {:ok, %{"created" => true, "monitor_id" => id}} =
             Package.execute_operation("integrity.demo_setup", instance, %{})

    assert %Monitor{application_instance_id: instance_id, entity_key: "programs"} =
             TestRepo.get!(Monitor, id)

    assert instance_id == instance.id

    assert {:ok, %{"created" => false, "monitor_id" => ^id}} =
             Package.execute_operation("integrity.demo_setup", instance, %{})
  end

  defp monitor(instance, status) do
    TestRepo.insert!(%Monitor{
      application_instance_id: instance.id,
      name: Atom.to_string(status),
      entity_key: "fixture",
      status: status
    })
  end

  defp record_issues(monitor, statuses) do
    fact = TestRepo.insert!(%Fact{monitor_id: monitor.id, key: "fixture", name: "Fixture"})

    source =
      TestRepo.insert!(%Source{
        monitor_id: monitor.id,
        name: "Fixture",
        key: "fixture",
        role: :source,
        url: "https://fixture.invalid/source"
      })

    for status <- statuses do
      TestRepo.insert!(%Issue{
        monitor_id: monitor.id,
        source_id: source.id,
        fact_id: fact.id,
        kind: :value_mismatch,
        status: status,
        ref_id: Atom.to_string(status),
        summary: "internal fixture",
        first_seen_at: ~U[2026-12-31 22:00:00Z],
        last_seen_at: ~U[2026-12-31 22:00:00Z]
      })
    end
  end

  defp record_run(monitor, inserted_at) do
    TestRepo.insert!(%Run{
      application_instance_id: monitor.application_instance_id,
      monitor_id: monitor.id,
      initiated_by_user_id: Ecto.UUID.generate(),
      status: :failed,
      inserted_at: inserted_at,
      error: %{"message" => "internal fixture"}
    })
  end
end
