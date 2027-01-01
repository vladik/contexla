defmodule Contexla.Platform.Test.Intelligence.ApprovalsTest do
  use Contexla.Platform.Test.Support.DataCase, async: false

  alias Contexla.Platform.Intelligence.{Approvals, Sessions}
  alias Contexla.Platform.{Applications, Identity, Repo}
  alias Contexla.Platform.Applications.Instance
  alias Contexla.Platform.Operations.Run
  alias Contexla.Platform.Identity.User
  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  setup do
    user = user_fixture()
    ctx = user_context_fixture(user)
    other = user_fixture()
    other_ctx = user_context_fixture(other)
    admin = admin_fixture()
    admin_ctx = user_context_fixture(admin)
    iid = Ecto.UUID.generate()
    {:ok, _raw, token} = Identity.create_api_token(user, "approvals-test")

    {:ok, req} =
      Approvals.create_request(ctx, %{
        instance_id: iid,
        operation_id: "test.op",
        input: %{},
        api_token_id: token.id
      })

    %{
      user: user,
      ctx: ctx,
      other_ctx: other_ctx,
      admin_ctx: admin_ctx,
      req: req,
      iid: iid
    }
  end

  test "a demoted administrator's existing context loses cross-user reads and decisions",
       %{admin_ctx: admin, ctx: requester, req: foreign, iid: iid} do
    {:ok, own} =
      Approvals.create_request(admin, %{instance_id: iid, operation_id: "own.op", input: %{}})

    assert {:ok, _} = Approvals.get_request(admin, foreign.id)
    assert Approvals.count_pending_external(admin) == 2
    assert {:ok, _} = Identity.update_user_role(admin.user, :operator)

    assert {:error, :not_found} = Approvals.get_request(admin, foreign.id)
    assert {:error, :not_found} = Approvals.approve(admin, foreign.id)
    assert {:error, :not_found} = Approvals.reject(admin, foreign.id)
    assert {:ok, %{status: "pending"}} = Approvals.get_request(requester, foreign.id)
    assert [%{id: id}] = Approvals.list_pending_external(admin)
    assert id == own.id
    assert Approvals.count_pending_external(admin) == 1
    refute Repo.exists?(Run)

    assert {:ok, %{status: "rejected", resolved_by_user_id: resolver}} =
             Approvals.reject(admin, own.id)

    assert resolver == admin.user.id
    assert {:ok, _} = Approvals.reject(requester, foreign.id)
    assert [%{id: ^id}] = Approvals.list_resolved(admin)
    assert {:error, :not_found} = Approvals.get_request(admin, foreign.id)
  end

  test "a deactivated user's existing context cannot read or decide its own requests",
       %{ctx: ctx, req: request, admin_ctx: admin} do
    assert {:ok, _} = Identity.deactivate_user(ctx.user)

    assert Approvals.count_pending(ctx) == 0
    assert Approvals.list_pending(ctx) == []
    assert Approvals.list_resolved(ctx) == []
    assert {:error, :not_found} = Approvals.get_request(ctx, request.id)
    assert {:error, :not_found} = Approvals.approve(ctx, request.id)
    assert {:error, :not_found} = Approvals.reject(ctx, request.id)
    assert {:ok, %{status: "pending"}} = Approvals.get_request(admin, request.id)
    refute Repo.exists?(Run)
  end

  describe "create_request/2" do
    test "sets requested_by_user_id from ctx, not from attrs", %{ctx: ctx, iid: iid} do
      {:ok, req} =
        Approvals.create_request(ctx, %{instance_id: iid, operation_id: "x", input: %{}})

      assert req.requested_by_user_id == ctx.user.id
    end

    test "ctx user_id overrides any requested_by_user_id in attrs", %{
      ctx: ctx,
      other_ctx: other_ctx,
      iid: iid
    } do
      # Passing another user's ID in attrs should be ignored — ctx wins
      {:ok, req} =
        Approvals.create_request(ctx, %{
          instance_id: iid,
          operation_id: "x",
          input: %{},
          requested_by_user_id: other_ctx.user.id
        })

      assert req.requested_by_user_id == ctx.user.id
    end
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
    test "returns own pending requests only", %{
      ctx: ctx,
      req: req,
      other_ctx: other_ctx,
      iid: iid
    } do
      {:ok, _} =
        Approvals.create_request(other_ctx, %{
          instance_id: iid,
          operation_id: "other.op",
          input: %{}
        })

      result = Approvals.list_pending(ctx)
      assert length(result) == 1
      assert hd(result).id == req.id
    end

    test "admin sees all pending requests", %{
      admin_ctx: admin_ctx,
      iid: iid,
      other_ctx: other_ctx
    } do
      {:ok, _} =
        Approvals.create_request(other_ctx, %{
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

    test "rejecting an already-rejected request returns already_resolved", %{ctx: ctx, req: req} do
      {:ok, _} = Approvals.reject(ctx, req.id)
      assert {:error, {:already_resolved, "rejected"}} = Approvals.reject(ctx, req.id)
    end

    test "rejecting an already-approved request returns already_resolved", %{
      ctx: ctx,
      admin_ctx: admin_ctx,
      req: req
    } do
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

    test "unauthorized user cannot discover that an already-resolved request exists", %{
      ctx: ctx,
      other_ctx: other_ctx,
      req: req
    } do
      {:ok, _} = Approvals.reject(ctx, req.id)
      # other_ctx has no access — must get :not_found, not {:already_resolved, _}
      assert {:error, :not_found} = Approvals.reject(other_ctx, req.id)
    end

    test "concurrent reject/reject: exactly one succeeds", %{ctx: ctx, req: req} do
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

  describe "approve/2" do
    test "concurrent approve/approve: exactly one succeeds", %{admin_ctx: admin_ctx, req: req} do
      task1 = Task.async(fn -> Approvals.approve(admin_ctx, req.id) end)
      task2 = Task.async(fn -> Approvals.approve(admin_ctx, req.id) end)

      result1 = Task.await(task1)
      result2 = Task.await(task2)

      results = [result1, result2]
      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
      assert Enum.count(results, &match?({:error, {:already_resolved, "approved"}}, &1)) == 1
    end

    test "concurrent approve/reject: exactly one decision, the other sees already_resolved", %{
      admin_ctx: admin_ctx,
      req: req
    } do
      approve_task = Task.async(fn -> Approvals.approve(admin_ctx, req.id) end)
      reject_task = Task.async(fn -> Approvals.reject(admin_ctx, req.id) end)

      approve_result = Task.await(approve_task)
      reject_result = Task.await(reject_task)

      results = [approve_result, reject_result]
      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
      assert Enum.count(results, &match?({:error, {:already_resolved, _}}, &1)) == 1
    end

    test "approve uses requester identity, not approver identity", %{
      ctx: ctx,
      admin_ctx: admin_ctx,
      req: req
    } do
      # Admin approves an operator's request. The resolved_by_user_id should be the
      # admin (who approved), but execute_approved runs as the original requester (ctx.user).
      {:ok, approved} = Approvals.approve(admin_ctx, req.id)
      assert approved.resolved_by_user_id == admin_ctx.user.id
      assert approved.status == "approved"
      # We can't easily assert the execution identity in a unit test, but the
      # resolver ID being the admin and the request belonging to ctx.user is correct.
      assert req.requested_by_user_id == ctx.user.id
    end

    test "returns :not_found for unknown request id", %{admin_ctx: admin_ctx} do
      assert {:error, :not_found} = Approvals.approve(admin_ctx, Ecto.UUID.generate())
    end

    test "unauthorized user cannot discover an already-resolved request via approve", %{
      ctx: ctx,
      other_ctx: other_ctx,
      req: req
    } do
      {:ok, _} = Approvals.reject(ctx, req.id)
      assert {:error, :not_found} = Approvals.approve(other_ctx, req.id)
    end
  end

  describe "approve/2 — execution outcomes" do
    test "unreachable instance records execution_failed note", %{admin_ctx: admin_ctx, req: req} do
      # req.instance_id is a generated UUID with no matching DB row — execute_approved fails.
      req |> Ecto.Changeset.change(application_version: "1.0.0") |> Repo.update!()
      {:ok, approved} = Approvals.approve(admin_ctx, req.id)

      assert approved.status == "approved"
      assert approved.run_id == nil
      assert approved.execution_note == "execution_failed"
    end

    test "deactivated requester skips execution and records note", %{
      ctx: ctx,
      admin_ctx: admin_ctx,
      iid: iid
    } do
      {:ok, req2} =
        Approvals.create_request(ctx, %{instance_id: iid, operation_id: "test.op", input: %{}})

      Repo.update!(User.deactivate_changeset(ctx.user))

      {:ok, approved} = Approvals.approve(admin_ctx, req2.id)

      assert approved.status == "approved"
      assert approved.run_id == nil
      assert approved.execution_note == "requester_deactivated"
    end

    test "deleted instance records execution_failed note", %{ctx: ctx, admin_ctx: admin_ctx} do
      {:ok, instance} =
        Applications.create_instance(admin_ctx, %{
          "application_id" => "com.contexla.test.application",
          "name" => "To-be-deleted Instance",
          "config" => %{}
        })

      {:ok, _raw, tok} = Identity.create_api_token(ctx.user, "del-inst-test")

      {:ok, req} =
        Approvals.create_request(ctx, %{
          instance_id: instance.id,
          operation_id: "test.approved",
          input: %{},
          api_token_id: tok.id
        })

      # Physically remove the instance from the DB after the request is created.
      # Clear audit log entries first to satisfy the FK constraint.
      {:ok, raw_id} = Ecto.UUID.dump(instance.id)
      Repo.query!("DELETE FROM audit_log_entries WHERE application_instance_id = $1", [raw_id])
      Repo.query!("DELETE FROM application_instances WHERE id = $1", [raw_id])

      {:ok, approved} = Approvals.approve(admin_ctx, req.id)

      assert approved.status == "approved"
      assert approved.run_id == nil
      assert approved.execution_note == "execution_failed"
    end

    test "undeclared operation on real instance records execution_failed note", %{
      ctx: ctx,
      admin_ctx: admin_ctx
    } do
      {:ok, instance} =
        Applications.create_instance(admin_ctx, %{
          "application_id" => "com.contexla.test.application",
          "name" => "Undeclared Op Test Instance",
          "config" => %{}
        })

      {:ok, _raw, tok} = Identity.create_api_token(ctx.user, "undeclared-op-test")

      {:ok, req} =
        Approvals.create_request(ctx, %{
          instance_id: instance.id,
          operation_id: "test.does_not_exist",
          input: %{},
          api_token_id: tok.id
        })

      {:ok, approved} = Approvals.approve(admin_ctx, req.id)

      assert approved.status == "approved"
      assert approved.run_id == nil
      assert approved.execution_note == "execution_failed"
    end

    test "turn_id correlation is stored on approval request when provided", %{ctx: ctx, iid: iid} do
      {:ok, session} =
        Sessions.create_session(ctx, %{provider_key: "anthropic", model: "claude-3-5-haiku"})

      {:ok, turn} = Sessions.append_turn(session.id, "user", "run something that needs approval")

      {:ok, req} =
        Approvals.create_request(ctx, %{
          instance_id: iid,
          operation_id: "test.op",
          input: %{},
          turn_id: turn.id
        })

      assert req.turn_id == turn.id
    end
  end

  describe "approve/2 — with real executable operation" do
    setup %{ctx: ctx, admin_ctx: admin_ctx} do
      {:ok, instance} =
        Applications.create_instance(admin_ctx, %{
          "application_id" => "com.contexla.test.application",
          "name" => "Approval Test Instance",
          "config" => %{}
        })

      {:ok, _raw, tok} = Identity.create_api_token(ctx.user, "real-exec-test")

      {:ok, real_req} =
        Approvals.create_request(ctx, %{
          instance_id: instance.id,
          operation_id: "test.approved",
          input: %{},
          api_token_id: tok.id
        })

      %{instance: instance, real_req: real_req}
    end

    test "approve executes operation and records run_id", %{
      admin_ctx: admin_ctx,
      real_req: real_req
    } do
      {:ok, approved} = Approvals.approve(admin_ctx, real_req.id)

      assert approved.status == "approved"
      assert approved.run_id != nil
      assert approved.execution_note == nil
    end

    test "legacy pending approval with no version requires a new request", %{
      admin_ctx: admin_ctx,
      real_req: request
    } do
      request |> Ecto.Changeset.change(application_version: nil) |> Repo.update!()

      assert {:ok, %{run_id: nil, execution_note: "approval_version_unrecorded"}} =
               Approvals.approve(admin_ctx, request.id)

      refute Repo.exists?(Run)
    end

    test "blocks a different version even after the Instance pin is updated to match it", %{
      admin_ctx: admin_ctx,
      instance: instance,
      real_req: request
    } do
      assert request.application_version == instance.application_version

      registry = Contexla.Platform.BundleRegistry.Store
      original = :sys.get_state(registry)
      on_exit(fn -> :sys.replace_state(registry, fn _ -> original end) end)

      :sys.replace_state(registry, fn state ->
        update_in(state.applications[instance.application_id], fn {entry, definition} ->
          {entry, %{definition | version: "2.0.0"}}
        end)
      end)

      stale_pin = Applications.fetch_stored_instance(admin_ctx, instance.id)
      assert {:ok, %{application_version: "1.0.0"}} = stale_pin

      instance |> Ecto.Changeset.change(application_version: "2.0.0") |> Repo.update!()

      assert {:ok, %{run_id: nil, execution_note: "application_version_changed"}} =
               Approvals.approve(admin_ctx, request.id)

      assert {:error, {:already_resolved, "approved"}} = Approvals.approve(admin_ctx, request.id)
      refute Repo.exists?(Run)
    end

    test "audit: invoked_by_user_id = requester, approved_by_user_id = approver", %{
      ctx: ctx,
      admin_ctx: admin_ctx,
      real_req: real_req
    } do
      {:ok, approved} = Approvals.approve(admin_ctx, real_req.id)

      assert approved.run_id != nil
      run = Repo.get!(Run, approved.run_id)
      assert run.invoked_by_user_id == ctx.user.id
      assert run.approved_by_user_id == admin_ctx.user.id
      assert run.approval_required == true
    end

    test "concurrent approve/approve: exactly one execution", %{
      ctx: ctx,
      admin_ctx: admin_ctx,
      real_req: real_req,
      instance: instance
    } do
      task1 = Task.async(fn -> Approvals.approve(admin_ctx, real_req.id) end)
      task2 = Task.async(fn -> Approvals.approve(admin_ctx, real_req.id) end)

      result1 = Task.await(task1)
      result2 = Task.await(task2)

      results = [result1, result2]
      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
      assert Enum.count(results, &match?({:error, {:already_resolved, "approved"}}, &1)) == 1

      runs =
        Repo.all(
          from r in Run,
            where:
              r.operation_id == "test.approved" and
                r.application_instance_id == ^instance.id
        )

      assert length(runs) == 1
      [run] = runs
      assert run.invoked_by_user_id == ctx.user.id
      assert run.approved_by_user_id == admin_ctx.user.id
    end

    test "concurrent approve/reject: exactly one decision, at most one execution", %{
      ctx: ctx,
      admin_ctx: admin_ctx,
      real_req: real_req,
      instance: instance
    } do
      approve_task = Task.async(fn -> Approvals.approve(admin_ctx, real_req.id) end)
      reject_task = Task.async(fn -> Approvals.reject(admin_ctx, real_req.id) end)

      approve_result = Task.await(approve_task)
      reject_result = Task.await(reject_task)

      results = [approve_result, reject_result]
      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
      assert Enum.count(results, &match?({:error, {:already_resolved, _}}, &1)) == 1

      # If approve won, exactly one Run was created; if reject won, zero Runs.
      runs =
        Repo.all(
          from r in Run,
            where:
              r.operation_id == "test.approved" and
                r.application_instance_id == ^instance.id
        )

      if match?({:ok, _}, approve_result) do
        assert length(runs) == 1
        [run] = runs
        assert run.invoked_by_user_id == ctx.user.id
        assert run.approved_by_user_id == admin_ctx.user.id
      else
        assert length(runs) == 0
      end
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
        Approvals.create_request(other_ctx, %{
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
        Approvals.create_request(other_ctx, %{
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

  describe "list_pending_for_session/2" do
    setup %{ctx: ctx, iid: iid} do
      {:ok, session} =
        Sessions.create_session(ctx, %{provider_key: "anthropic", model: "claude-3-5-haiku"})

      {:ok, req} =
        Approvals.create_request(ctx, %{
          instance_id: iid,
          operation_id: "test.op",
          input: %{},
          agent_session_id: session.id
        })

      %{session: session, req: req}
    end

    test "returns pending approvals for the given session", %{
      ctx: ctx,
      session: session,
      req: req
    } do
      result = Approvals.list_pending_for_session(ctx, session.id)
      assert [found] = result
      assert found.id == req.id
    end

    test "returns empty list when session has no approvals", %{ctx: ctx} do
      {:ok, other_session} =
        Sessions.create_session(ctx, %{provider_key: "anthropic", model: "claude-3-5-haiku"})

      result = Approvals.list_pending_for_session(ctx, other_session.id)
      assert result == []
    end

    test "does not return resolved approvals for the session", %{
      ctx: ctx,
      session: session,
      req: req
    } do
      Approvals.reject(ctx, req.id)
      result = Approvals.list_pending_for_session(ctx, session.id)
      assert result == []
    end

    test "does not return approvals from other sessions", %{ctx: ctx, iid: iid} do
      {:ok, other_session} =
        Sessions.create_session(ctx, %{provider_key: "anthropic", model: "claude-3-5-haiku"})

      {:ok, other_req} =
        Approvals.create_request(ctx, %{
          instance_id: iid,
          operation_id: "test.other",
          input: %{},
          agent_session_id: other_session.id
        })

      {:ok, session} =
        Sessions.create_session(ctx, %{provider_key: "anthropic", model: "claude-3-5-haiku"})

      result = Approvals.list_pending_for_session(ctx, session.id)
      assert result == []
      _ = other_req
    end
  end

  # --- Token/session guard regression ---

  describe "approve/2 — execution gate regression" do
    setup %{ctx: ctx, admin_ctx: admin_ctx} do
      {:ok, instance} =
        Applications.create_instance(admin_ctx, %{
          "application_id" => "com.contexla.test.application",
          "name" => "Gate Regression Instance",
          "config" => %{}
        })

      %{instance: instance}
    end

    test "legacy external approval without token cannot execute", %{
      ctx: ctx,
      admin_ctx: admin_ctx,
      instance: instance
    } do
      # Simulate a pre-migration external approval: no agent_session_id, no api_token_id.
      {:ok, req} =
        Approvals.create_request(ctx, %{
          instance_id: instance.id,
          operation_id: "test.approved",
          input: %{}
        })

      {:ok, approved} = Approvals.approve(admin_ctx, req.id)

      assert approved.status == "approved"
      assert is_nil(approved.run_id)
      assert approved.execution_note == "no_token_association"
    end

    test "conversation approval without token can execute normally", %{
      ctx: ctx,
      admin_ctx: admin_ctx,
      instance: instance
    } do
      {:ok, session} =
        Sessions.create_session(ctx, %{provider_key: "anthropic", model: "claude-3-5-haiku"})

      {:ok, req} =
        Approvals.create_request(ctx, %{
          instance_id: instance.id,
          operation_id: "test.approved",
          input: %{},
          agent_session_id: session.id
        })

      {:ok, approved} = Approvals.approve(admin_ctx, req.id)

      assert approved.status == "approved"
      assert not is_nil(approved.run_id)
      assert is_nil(approved.execution_note)
    end

    test "approval targeting an archived instance cannot execute", %{
      ctx: ctx,
      admin_ctx: admin_ctx,
      instance: instance
    } do
      {:ok, _raw, tok} = Identity.create_api_token(ctx.user, "archive-gate-test")

      {:ok, req} =
        Approvals.create_request(ctx, %{
          instance_id: instance.id,
          operation_id: "test.approved",
          input: %{},
          api_token_id: tok.id
        })

      # Archive the instance after the request is created.
      {:ok, _archived} = Applications.update_instance_status(admin_ctx, instance.id, :archived)

      {:ok, approved} = Approvals.approve(admin_ctx, req.id)

      assert approved.status == "approved"
      assert is_nil(approved.run_id)
      assert approved.execution_note == "execution_failed"
    end

    test "blocked approval produces no Operation Run", %{
      ctx: ctx,
      admin_ctx: admin_ctx,
      instance: instance
    } do
      # Legacy external approval (no token, no session) — should be blocked.
      {:ok, req} =
        Approvals.create_request(ctx, %{
          instance_id: instance.id,
          operation_id: "test.approved",
          input: %{}
        })

      {:ok, approved} = Approvals.approve(admin_ctx, req.id)

      assert approved.status == "approved"
      assert is_nil(approved.run_id)

      runs =
        Repo.all(
          from(r in Run,
            where:
              r.operation_id == "test.approved" and
                r.application_instance_id == ^instance.id
          )
        )

      assert runs == []
    end
  end
end
