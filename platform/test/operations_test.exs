defmodule Contexla.Platform.Test.OperationsTest do
  use Contexla.Platform.Test.Support.DataCase, async: false

  alias Contexla.Platform.Operations
  alias Contexla.Platform.Operations.Run
  alias Contexla.Platform.Applications

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  setup do
    scope = user_scope_fixture()

    {:ok, instance} =
      Applications.create_instance(scope, %{
        "application_id" => "com.contexla.test.application",
        "name" => "Operation Instance",
        "config" => %{}
      })

    %{scope: scope, instance: instance}
  end

  test "invokes only a declared Operation and records bounded audit data", context do
    assert {:ok, %{"echo" => "hello"}, run} =
             Operations.invoke(
               context.scope,
               context.instance.id,
               "test.echo",
               %{"message" => "hello"}
             )

    assert run.status == :succeeded
    assert run.input == %{"message" => "hello"}
    assert run.output == %{"type" => "result"}
    assert run.application_version == "1.0.0"
    assert Repo.get!(Run, run.id).completed_at

    Oban.Testing.assert_enqueued(
      [
        repo: Repo,
        worker: Contexla.Platform.Webhooks.DispatchWorker,
        args: %{run_id: run.id, event_type: "operation.completed"}
      ],
      500
    )
  end

  test "rejects undeclared Operations without creating a run", context do
    assert {:error, :operation_not_declared} =
             Operations.invoke(
               context.scope,
               context.instance.id,
               "test.unknown",
               %{}
             )

    refute Repo.exists?(Run)
  end

  test "validates input and rejects undeclared fields", context do
    assert {:error, %{path: "$", unexpected: ["extra"]}} =
             Operations.invoke(
               context.scope,
               context.instance.id,
               "test.echo",
               %{"message" => "hello", "extra" => "not declared"}
             )

    refute Repo.exists?(Run)
  end

  test "requires explicit approval and records the authenticated approver", context do
    assert {:error, {:approval_required, "test.approved", "1.0.0"}} =
             Operations.invoke(
               context.scope,
               context.instance.id,
               "test.approved",
               %{}
             )

    refute Repo.exists?(Run)

    assert {:ok, %{"approved" => true}, run} =
             Operations.invoke(
               context.scope,
               context.instance.id,
               "test.approved",
               %{},
               approved: true
             )

    assert run.approval_required
    assert run.approved_by_user_id == context.scope.user.id
    assert run.approved_at
  end

  test "allows GET-style transport only for declared read Operations", context do
    Phoenix.PubSub.subscribe(Contexla.PubSub, "activity:instance:#{context.instance.id}")

    assert {:error, :operation_requires_post} =
             Operations.invoke(
               context.scope,
               context.instance.id,
               "test.echo",
               %{"message" => "hello"},
               transport: :read
             )

    assert {:download, "downloaded", _options, run} =
             Operations.invoke(
               context.scope,
               context.instance.id,
               "test.download",
               %{},
               transport: :read
             )

    assert run.output["type"] == "download"
    assert Repo.get!(Run, run.id).status == :succeeded
    assert_received {:invocation_completed, %{id: id}} when id == run.id

    Oban.Testing.refute_enqueued(
      [repo: Repo, worker: Contexla.Platform.Webhooks.DispatchWorker, args: %{run_id: run.id}],
      100
    )
  end

  test "Agent/MCP read dispatch rejects a drifting pin without updating the Instance", context do
    drifting =
      context.instance
      |> Ecto.Changeset.change(application_version: "0.9.0")
      |> Repo.update!()

    assert {:error, "Operation error: Application Instance version differs"} =
             Contexla.Platform.Intelligence.Tools.dispatch(context.scope, "test__download", %{
               "instance_id" => drifting.id
             })

    assert Repo.reload!(drifting) == drifting
    refute Repo.exists?(Run)
  end

  test "records a normalized failure without persisting arbitrary error details", context do
    assert {:error, :expected_failure, run} =
             Operations.invoke(
               context.scope,
               context.instance.id,
               "test.failure",
               %{}
             )

    assert run.status == :failed
    assert run.error == %{"code" => "expected_failure"}
  end
end
