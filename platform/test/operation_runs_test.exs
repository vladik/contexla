defmodule Contexla.Platform.Test.OperationRunsTest do
  use Contexla.Platform.Test.Support.DataCase, async: false

  alias Contexla.Platform.OperationRuns
  alias Contexla.Platform.OperationRuns.Run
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
             OperationRuns.invoke(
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
  end

  test "rejects undeclared Operations without creating a run", context do
    assert {:error, :operation_not_declared} =
             OperationRuns.invoke(
               context.scope,
               context.instance.id,
               "test.unknown",
               %{}
             )

    refute Repo.exists?(Run)
  end

  test "validates input and rejects undeclared fields", context do
    assert {:error, %{path: "$", unexpected: ["extra"]}} =
             OperationRuns.invoke(
               context.scope,
               context.instance.id,
               "test.echo",
               %{"message" => "hello", "extra" => "not declared"}
             )

    refute Repo.exists?(Run)
  end

  test "requires explicit approval and records the authenticated approver", context do
    assert {:error, {:approval_required, "test.approved"}} =
             OperationRuns.invoke(
               context.scope,
               context.instance.id,
               "test.approved",
               %{}
             )

    refute Repo.exists?(Run)

    assert {:ok, %{"approved" => true}, run} =
             OperationRuns.invoke(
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
    assert {:error, :operation_requires_post} =
             OperationRuns.invoke(
               context.scope,
               context.instance.id,
               "test.echo",
               %{"message" => "hello"},
               transport: :read
             )

    assert {:download, "downloaded", _options, run} =
             OperationRuns.invoke(
               context.scope,
               context.instance.id,
               "test.download",
               %{},
               transport: :read
             )

    assert run.output["type"] == "download"
  end

  test "records a normalized failure without persisting arbitrary error details", context do
    assert {:error, :expected_failure, run} =
             OperationRuns.invoke(
               context.scope,
               context.instance.id,
               "test.failure",
               %{}
             )

    assert run.status == :failed
    assert run.error == %{"code" => "expected_failure"}
  end
end
