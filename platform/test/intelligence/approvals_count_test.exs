defmodule Contexla.Platform.Test.Intelligence.ApprovalsCountTest do
  use Contexla.Platform.Test.Support.DataCase, async: false

  alias Contexla.Platform.Intelligence.{Approvals, ApprovalRequest}
  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  setup do
    user = user_fixture()
    ctx = user_context_fixture(user)
    instance_id = Ecto.UUID.generate()
    %{user: user, ctx: ctx, instance_id: instance_id}
  end

  test "count_pending/1 returns zero when there are no requests", %{ctx: ctx} do
    assert Approvals.count_pending(ctx) == 0
  end

  test "count_pending/1 counts only the requesting user's pending requests", %{
    ctx: ctx,
    user: user,
    instance_id: iid
  } do
    pending_attrs = %{
      requested_by_user_id: user.id,
      instance_id: iid,
      operation_id: "test.op",
      input: %{}
    }

    {:ok, _} = Approvals.create_request(pending_attrs)
    {:ok, _} = Approvals.create_request(pending_attrs)

    assert Approvals.count_pending(ctx) == 2
  end

  test "count_pending/1 excludes another user's pending requests", %{ctx: ctx, instance_id: iid} do
    other_user = user_fixture()

    {:ok, _} =
      Approvals.create_request(%{
        requested_by_user_id: other_user.id,
        instance_id: iid,
        operation_id: "test.op",
        input: %{}
      })

    assert Approvals.count_pending(ctx) == 0
  end

  test "count_pending/1 excludes approved and rejected requests", %{
    ctx: ctx,
    user: user,
    instance_id: iid
  } do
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

    assert Approvals.count_pending(ctx) == 1
  end

  test "admin context counts all users' pending requests", %{user: user, instance_id: iid} do
    admin = admin_fixture()
    admin_ctx = user_context_fixture(admin)
    other_user = user_fixture()

    for uid <- [user.id, other_user.id] do
      {:ok, _} =
        Approvals.create_request(%{
          requested_by_user_id: uid,
          instance_id: iid,
          operation_id: "test.op",
          input: %{}
        })
    end

    assert Approvals.count_pending(admin_ctx) == 2
  end
end
