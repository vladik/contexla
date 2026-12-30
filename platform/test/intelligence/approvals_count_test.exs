defmodule Contexla.Platform.Test.Intelligence.ApprovalsCountTest do
  use Contexla.Platform.Test.Support.DataCase, async: false

  alias Contexla.Platform.Intelligence.{Approvals, ApprovalRequest}
  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  setup do
    user = user_fixture()
    instance_id = Ecto.UUID.generate()
    %{user: user, instance_id: instance_id}
  end

  test "count_pending/0 returns zero when there are no requests", _ do
    assert Approvals.count_pending() == 0
  end

  test "count_pending/0 counts only pending requests", %{user: user, instance_id: iid} do
    pending_attrs = %{
      requested_by_user_id: user.id,
      instance_id: iid,
      operation_id: "test.op",
      input: %{}
    }

    {:ok, _} = Approvals.create_request(pending_attrs)
    {:ok, _} = Approvals.create_request(pending_attrs)

    assert Approvals.count_pending() == 2
  end

  test "count_pending/0 excludes approved and rejected requests", %{user: user, instance_id: iid} do
    base = %{
      requested_by_user_id: user.id,
      instance_id: iid,
      operation_id: "test.op",
      input: %{}
    }

    {:ok, _} = Approvals.create_request(base)

    Repo.insert!(%ApprovalRequest{
      requested_by_user_id: user.id,
      instance_id: iid,
      operation_id: "test.op",
      input: %{},
      status: "approved",
      resolved_by_user_id: user.id,
      resolved_at: DateTime.utc_now(:second)
    })

    Repo.insert!(%ApprovalRequest{
      requested_by_user_id: user.id,
      instance_id: iid,
      operation_id: "test.op",
      input: %{},
      status: "rejected",
      resolved_by_user_id: user.id,
      resolved_at: DateTime.utc_now(:second)
    })

    assert Approvals.count_pending() == 1
  end
end
