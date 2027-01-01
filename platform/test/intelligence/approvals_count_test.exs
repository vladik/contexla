defmodule Contexla.Platform.Test.Intelligence.ApprovalsCountTest do
  use Contexla.Platform.Test.Support.DataCase, async: false

  alias Contexla.Platform.Intelligence.{Approvals, ApprovalRequest, Sessions}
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
    instance_id: iid
  } do
    base = %{instance_id: iid, operation_id: "test.op", input: %{}}
    {:ok, _} = Approvals.create_request(ctx, base)
    {:ok, _} = Approvals.create_request(ctx, base)

    assert Approvals.count_pending(ctx) == 2
  end

  test "count_pending/1 excludes another user's pending requests", %{ctx: ctx, instance_id: iid} do
    other_ctx = user_context_fixture(user_fixture())

    {:ok, _} =
      Approvals.create_request(other_ctx, %{instance_id: iid, operation_id: "test.op", input: %{}})

    assert Approvals.count_pending(ctx) == 0
  end

  test "count_pending/1 excludes approved and rejected requests", %{
    ctx: ctx,
    user: user,
    instance_id: iid
  } do
    {:ok, _} =
      Approvals.create_request(ctx, %{instance_id: iid, operation_id: "test.op", input: %{}})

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

  describe "count_pending_sessions/1" do
    test "returns zero when there are no requests", %{ctx: ctx} do
      assert Approvals.count_pending_sessions(ctx) == 0
    end

    test "excludes pending requests without a session", %{ctx: ctx, instance_id: iid} do
      {:ok, _} =
        Approvals.create_request(ctx, %{instance_id: iid, operation_id: "test.op", input: %{}})

      assert Approvals.count_pending_sessions(ctx) == 0
    end

    test "counts only pending requests linked to a session", %{ctx: ctx, instance_id: iid} do
      {:ok, session} = Sessions.create_session(ctx, %{provider_key: "test", model: "test"})

      {:ok, _} =
        Approvals.create_request(ctx, %{
          instance_id: iid,
          operation_id: "test.op",
          input: %{},
          agent_session_id: session.id
        })

      {:ok, _} =
        Approvals.create_request(ctx, %{instance_id: iid, operation_id: "test.op", input: %{}})

      assert Approvals.count_pending_sessions(ctx) == 1
    end
  end

  describe "count_pending_external/1" do
    test "returns zero when there are no requests", %{ctx: ctx} do
      assert Approvals.count_pending_external(ctx) == 0
    end

    test "counts only pending requests without a session", %{ctx: ctx, instance_id: iid} do
      {:ok, _} =
        Approvals.create_request(ctx, %{instance_id: iid, operation_id: "test.op", input: %{}})

      assert Approvals.count_pending_external(ctx) == 1
    end

    test "excludes session-linked requests", %{ctx: ctx, instance_id: iid} do
      {:ok, session} = Sessions.create_session(ctx, %{provider_key: "test", model: "test"})

      {:ok, _} =
        Approvals.create_request(ctx, %{
          instance_id: iid,
          operation_id: "test.op",
          input: %{},
          agent_session_id: session.id
        })

      assert Approvals.count_pending_external(ctx) == 0
    end

    test "counts non-session requests independently from session requests", %{
      ctx: ctx,
      instance_id: iid
    } do
      {:ok, session} = Sessions.create_session(ctx, %{provider_key: "test", model: "test"})

      {:ok, _} =
        Approvals.create_request(ctx, %{
          instance_id: iid,
          operation_id: "test.op",
          input: %{},
          agent_session_id: session.id
        })

      {:ok, _} =
        Approvals.create_request(ctx, %{instance_id: iid, operation_id: "test.op", input: %{}})

      assert Approvals.count_pending_external(ctx) == 1
      assert Approvals.count_pending_sessions(ctx) == 1
    end
  end

  test "admin context counts all users' pending requests", %{user: user, instance_id: iid} do
    admin_ctx = user_context_fixture(admin_fixture())
    other_ctx = user_context_fixture(user_fixture())

    # user's request via their own ctx
    user_ctx = user_context_fixture(user)

    {:ok, _} =
      Approvals.create_request(user_ctx, %{instance_id: iid, operation_id: "test.op", input: %{}})

    {:ok, _} =
      Approvals.create_request(other_ctx, %{instance_id: iid, operation_id: "test.op", input: %{}})

    assert Approvals.count_pending(admin_ctx) == 2
  end
end
