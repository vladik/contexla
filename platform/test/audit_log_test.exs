defmodule Contexla.Platform.Test.AuditLogTest do
  use Contexla.Platform.Test.Support.DataCase, async: true

  alias Contexla.Platform.AuditLog
  alias Contexla.Platform.AuditLog.Database.Entry
  alias Contexla.Platform.Repo

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  test "records an actor-attributed append-only entry" do
    scope = user_scope_fixture()

    assert {:ok, entry} =
             AuditLog.record(scope, %{
               action: "package.inspected",
               resource_type: "application_package",
               resource_id: "com.example.audit@1.0.0",
               metadata: %{"result" => "accepted"}
             })

    assert entry.actor_user_id == scope.user.id
    assert entry.metadata == %{"result" => "accepted"}
    assert Repo.get!(Entry, entry.id).action == "package.inspected"
  end

  test "rejects arbitrary action names" do
    scope = user_scope_fixture()

    assert {:error, changeset} =
             AuditLog.record(scope, %{
               action: "Unsafe Action",
               resource_type: "test",
               resource_id: "1"
             })

    assert "has invalid format" in errors_on(changeset).action
  end
end
