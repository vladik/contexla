defmodule Contexla.Applications.ContentFeeder.Test.StatusQueryTest do
  use ExUnit.Case, async: false

  alias Contexla.Applications.Sdk.Instance
  alias Contexla.Applications.ContentFeeder.Package

  defmodule TestRepo do
    use Ecto.Repo, otp_app: :content_feeder, adapter: Ecto.Adapters.Postgres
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

  alias Contexla.Applications.ContentFeeder.{Feed, Run}

  test "counts only the selected Instance feeds and returns at most five latest Runs" do
    selected = instance()
    other = instance()
    empty = instance()
    active = feed(selected, :active)
    feed(selected, :paused)
    unrelated = feed(other, :active)
    time = ~U[2026-12-31 22:00:00Z]

    runs =
      for offset <- 1..6 do
        run(selected, active, DateTime.add(time, offset, :second))
      end

    run(other, unrelated, DateTime.add(time, 7, :second))
    expected = runs |> Enum.reverse() |> Enum.take(5) |> Enum.map(& &1.id)
    before = {TestRepo.all(Feed), TestRepo.all(Run)}

    assert {:ok, status} = Package.execute_operation("feeder.get_status", selected, %{})
    assert status["instance_id"] == selected.id
    assert status["feed_count"] == 2
    assert status["active_feed_count"] == 1
    assert status["paused_feed_count"] == 1
    assert Enum.map(status["recent_runs"], & &1["id"]) == expected

    assert Enum.all?(status["recent_runs"], fn run ->
             run["feed_id"] == active.id and run["status"] == "failed" and
               not Map.has_key?(run, "error")
           end)

    assert {:ok, %{"feed_count" => 1}} =
             Package.execute_operation("feeder.get_status", other, %{})

    assert {:ok,
            %{
              "feed_count" => 0,
              "active_feed_count" => 0,
              "paused_feed_count" => 0,
              "recent_runs" => []
            }} = Package.execute_operation("feeder.get_status", empty, %{})

    assert {TestRepo.all(Feed), TestRepo.all(Run)} == before
  end

  defp feed(instance, status) do
    TestRepo.insert!(%Feed{
      application_instance_id: instance.id,
      name: Atom.to_string(status),
      url: "https://fixture.invalid/feed",
      status: status
    })
  end

  defp run(instance, feed, inserted_at) do
    TestRepo.insert!(%Run{
      application_instance_id: instance.id,
      feed_id: feed.id,
      status: :failed,
      inserted_at: inserted_at,
      error: %{"message" => "internal fixture"}
    })
  end
end
