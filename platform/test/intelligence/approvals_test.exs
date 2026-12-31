defmodule Contexla.Platform.Test.Intelligence.ApprovalsTest do
  use Contexla.Platform.Test.Support.DataCase, async: false

  alias Contexla.Platform.Intelligence.Approvals
  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  setup do
    user = user_fixture()
    ctx = user_context_fixture(user)
    other = user_fixture()
    other_ctx = user_context_fixture(other)
    admin = admin_fixture()
    admin_ctx = user_context_fixture(admin)
    iid = Ecto.UUID.generate()

    pending_attrs = %{
      requested_by_user_id: user.id,
      instance_id: iid,
      operation_id: "test.op",
      input: %{}
    }

    {:ok, req} = Approvals.create_request(pending_attrs)

    %{
      user: user,
      ctx: ctx,
      other_ctx: other_ctx,
      admin_ctx: admin_ctx,
      req: req,
      iid: iid
    }
  end

  describe "get_request/2" do
    test "returns own pending request", %{ctx: ctx, req: req} do
      assert {:ok, found} = Approvals.get_request(ctx, req.id)
      assert found.id == req.id
    end

    test "returns :not_found for another user's request", %{other_ctx: other_ctx, req: req} do
      assert {:error, :not_found} = Approvals.get_request(other_ctx, req.id)
    end

    test "admin can get any user's request", %{admin_ctx: admin_ctx, req: req} do
      assert {:ok, found} = Approvals.get_request(admin_ctx, req.id)
      assert found.id == req.id
    end

    test "returns :not_found for unknown id", %{ctx: ctx} do
      assert {:error, :not_found} = Approvals.get_request(ctx, Ecto.UUID.generate())
    end
  end

  describe "list_pending/1" do
    test "returns own pending requests only", %{ctx: ctx, req: req, other_ctx: other_ctx, iid: iid} do
      {:ok, _} =
        Approvals.create_request(%{
          requested_by_user_id: other_ctx.user.id,
          instance_id: iid,
          operation_id: "other.op",
          input: %{}
        })

      result = Approvals.list_pending(ctx)
      assert length(result) == 1
      assert hd(result).id == req.id
    end

    test "admin sees all pending requests", %{admin_ctx: admin_ctx, iid: iid, other_ctx: other_ctx} do
      {:ok, _} =
        Approvals.create_request(%{
          requested_by_user_id: other_ctx.user.id,
          instance_id: iid,
          operation_id: "other.op",
          input: %{}
        })

      result = Approvals.list_pending(admin_ctx)
      assert length(result) == 2
    end
  end

  describe "reject/2" do
    test "rejects own pending request", %{ctx: ctx, req: req} do
      assert {:ok, rejected} = Approvals.reject(ctx, req.id)
      assert rejected.status == "rejected"
      assert rejected.resolved_by_user_id == ctx.user.id
      assert rejected.resolved_at != nil
    end

    test "another user cannot reject the request", %{other_ctx: other_ctx, req: req} do
      assert {:error, :not_found} = Approvals.reject(other_ctx, req.id)
    end

    test "admin can reject any user's request", %{admin_ctx: admin_ctx, req: req} do
      assert {:ok, rejected} = Approvals.reject(admin_ctx, req.id)
      assert rejected.status == "rejected"
    end

    test "rejecting an already-rejected request returns already_resolved error", %{
      ctx: ctx,
      req: req
    } do
      {:ok, _} = Approvals.reject(ctx, req.id)
      assert {:error, {:already_resolved, "rejected"}} = Approvals.reject(ctx, req.id)
    end

    test "rejecting an already-approved request returns already_resolved error", %{
      ctx: ctx,
      admin_ctx: admin_ctx,
      req: req
    } do
      # Approve it via admin (bypasses actual operation invocation path in test)
      Repo.update_all(
        from(r in Contexla.Platform.Intelligence.ApprovalRequest, where: r.id == ^req.id),
        set: [
          status: "approved",
          resolved_by_user_id: admin_ctx.user.id,
          resolved_at: DateTime.utc_now(:second)
        ]
      )

      assert {:error, {:already_resolved, "approved"}} = Approvals.reject(ctx, req.id)
    end

    test "concurrent reject/reject: second returns already_resolved", %{ctx: ctx, req: req} do
      task1 = Task.async(fn -> Approvals.reject(ctx, req.id) end)
      task2 = Task.async(fn -> Approvals.reject(ctx, req.id) end)

      result1 = Task.await(task1)
      result2 = Task.await(task2)

      results = [result1, result2]
      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
      assert Enum.count(results, &match?({:error, {:already_resolved, _}}, &1)) == 1
    end

    test "returns :not_found for unknown request id", %{ctx: ctx} do
      assert {:error, :not_found} = Approvals.reject(ctx, Ecto.UUID.generate())
    end
  end

  describe "list_resolved/2" do
    test "returns own resolved requests only", %{
      ctx: ctx,
      req: req,
      other_ctx: other_ctx,
      iid: iid
    } do
      {:ok, other_req} =
        Approvals.create_request(%{
          requested_by_user_id: other_ctx.user.id,
          instance_id: iid,
          operation_id: "other.op",
          input: %{}
        })

      Approvals.reject(ctx, req.id)
      Approvals.reject(other_ctx, other_req.id)

      result = Approvals.list_resolved(ctx)
      assert length(result) == 1
      assert hd(result).id == req.id
    end

    test "admin sees all resolved requests", %{
      ctx: ctx,
      req: req,
      other_ctx: other_ctx,
      admin_ctx: admin_ctx,
      iid: iid
    } do
      {:ok, other_req} =
        Approvals.create_request(%{
          requested_by_user_id: other_ctx.user.id,
          instance_id: iid,
          operation_id: "other.op",
          input: %{}
        })

      Approvals.reject(ctx, req.id)
      Approvals.reject(other_ctx, other_req.id)

      result = Approvals.list_resolved(admin_ctx)
      assert length(result) == 2
    end
  end
end
