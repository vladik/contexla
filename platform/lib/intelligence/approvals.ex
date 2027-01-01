defmodule Contexla.Platform.Intelligence.Approvals do
  @moduledoc "CRUD and resolution for agent approval requests."

  import Ecto.Query, warn: false

  alias Contexla.Platform.{Identity, Operations, Repo}
  alias Contexla.Platform.Identity.{UserContext, User}
  alias Contexla.Platform.Intelligence.ApprovalRequest

  @pubsub Contexla.PubSub
  @pending_changed_topic "approvals:pending_changed"

  # --- Write ---

  @spec create_request(UserContext.t(), map()) ::
          {:ok, ApprovalRequest.t()} | {:error, Ecto.Changeset.t()}
  def create_request(%UserContext{user: user} = _ctx, attrs) do
    result =
      %ApprovalRequest{}
      |> ApprovalRequest.changeset(Map.put(attrs, :requested_by_user_id, user.id))
      |> Repo.insert()

    if match?({:ok, _}, result),
      do: Phoenix.PubSub.broadcast(@pubsub, @pending_changed_topic, :approvals_changed)

    result
  end

  @spec approve(UserContext.t(), binary()) :: {:ok, ApprovalRequest.t()} | {:error, term()}
  def approve(%UserContext{user: %User{} = approver} = ctx, request_id) do
    now = DateTime.utc_now(:second)

    # Atomic conditional claim: only succeeds if status is still pending and
    # the caller is authorized. Zero rows returned = already resolved or unauthorized.
    case Repo.update_all(
           pending_claim_query(ctx, request_id),
           set: [status: "approved", resolved_by_user_id: approver.id, resolved_at: now]
         ) do
      {1, _} ->
        claimed_req = Repo.get!(ApprovalRequest, request_id)

        # Execute as the original requester, not the approver. Skip and record note
        # if the requester no longer exists or has been deactivated.
        {run_id, execution_note} =
          case Repo.get(User, claimed_req.requested_by_user_id) do
            nil ->
              {nil, "requester_not_found"}

            %User{deactivated_at: at} when not is_nil(at) ->
              {nil, "requester_deactivated"}

            requester ->
              invoke_ctx = UserContext.for_user(requester)

              case execute_approved(invoke_ctx, claimed_req, approver_id: approver.id) do
                {:ok, rid} -> {rid, nil}
                {:error, note} -> {nil, note}
              end
          end

        update_attrs = if run_id, do: [run_id: run_id], else: []

        update_attrs =
          if execution_note,
            do: Keyword.put(update_attrs, :execution_note, execution_note),
            else: update_attrs

        if update_attrs != [] do
          Repo.update_all(
            from(r in ApprovalRequest, where: r.id == ^claimed_req.id),
            set: update_attrs
          )
        end

        result = {:ok, %{claimed_req | run_id: run_id, execution_note: execution_note}}
        Phoenix.PubSub.broadcast(@pubsub, @pending_changed_topic, :approvals_changed)
        result

      {0, _} ->
        describe_failed_claim(ctx, request_id)
    end
  end

  @spec reject(UserContext.t(), binary()) :: {:ok, ApprovalRequest.t()} | {:error, term()}
  def reject(%UserContext{user: %User{} = user} = ctx, request_id) do
    now = DateTime.utc_now(:second)

    case Repo.update_all(
           pending_claim_query(ctx, request_id),
           set: [status: "rejected", resolved_by_user_id: user.id, resolved_at: now]
         ) do
      {1, _} ->
        result = {:ok, Repo.get!(ApprovalRequest, request_id)}
        Phoenix.PubSub.broadcast(@pubsub, @pending_changed_topic, :approvals_changed)
        result

      {0, _} ->
        describe_failed_claim(ctx, request_id)
    end
  end

  # --- Read ---

  @spec count_pending(UserContext.t()) :: non_neg_integer()
  def count_pending(%UserContext{} = ctx) do
    base_pending_query(ctx)
    |> Repo.aggregate(:count)
  end

  @spec count_pending_sessions(UserContext.t()) :: non_neg_integer()
  def count_pending_sessions(%UserContext{} = ctx) do
    base_pending_query(ctx)
    |> where([r], not is_nil(r.agent_session_id))
    |> Repo.aggregate(:count)
  end

  @spec count_pending_external(UserContext.t()) :: non_neg_integer()
  def count_pending_external(%UserContext{} = ctx) do
    base_pending_query(ctx)
    |> where([r], is_nil(r.agent_session_id))
    |> Repo.aggregate(:count)
  end

  @spec list_pending_external(UserContext.t()) :: [ApprovalRequest.t()]
  def list_pending_external(%UserContext{} = ctx) do
    base_pending_query(ctx)
    |> where([r], is_nil(r.agent_session_id))
    |> order_by([r], asc: r.inserted_at)
    |> Repo.all()
  end

  @spec list_pending(UserContext.t()) :: [ApprovalRequest.t()]
  def list_pending(%UserContext{} = ctx) do
    base_pending_query(ctx)
    |> order_by([r], asc: r.inserted_at)
    |> Repo.all()
  end

  @spec list_pending_for_session(UserContext.t(), binary()) :: [ApprovalRequest.t()]
  def list_pending_for_session(%UserContext{} = ctx, session_id) do
    base_pending_query(ctx)
    |> where([r], r.agent_session_id == ^session_id)
    |> order_by([r], asc: r.inserted_at)
    |> Repo.all()
  end

  @spec list_for_session(UserContext.t(), binary()) :: [ApprovalRequest.t()]
  def list_for_session(%UserContext{} = ctx, session_id) do
    base_query(ctx)
    |> where([r], r.agent_session_id == ^session_id)
    |> order_by([r], asc: r.inserted_at)
    |> Repo.all()
  end

  @spec list_resolved(UserContext.t(), keyword()) :: [ApprovalRequest.t()]
  def list_resolved(%UserContext{} = ctx, opts \\ []) do
    limit = Keyword.get(opts, :limit, 20)

    base_query(ctx)
    |> where([r], r.status in ["approved", "rejected"])
    |> order_by([r], desc: r.resolved_at)
    |> limit(^limit)
    |> Repo.all()
  end

  @spec get_request(UserContext.t(), binary()) ::
          {:ok, ApprovalRequest.t()} | {:error, :not_found}
  def get_request(%UserContext{} = ctx, request_id) do
    case Repo.get(ApprovalRequest, request_id) do
      nil ->
        {:error, :not_found}

      %ApprovalRequest{} = req ->
        if authorized_to_access?(ctx, req), do: {:ok, req}, else: {:error, :not_found}
    end
  end

  # --- Private ---

  defp admin?(%UserContext{role: :admin}), do: true
  defp admin?(_), do: false

  defp base_query(ctx) do
    if admin?(ctx) do
      from(r in ApprovalRequest)
    else
      from(r in ApprovalRequest, where: r.requested_by_user_id == ^ctx.user.id)
    end
  end

  defp base_pending_query(ctx) do
    base_query(ctx) |> where([r], r.status == "pending")
  end

  defp pending_claim_query(ctx, request_id) do
    base_pending_query(ctx) |> where([r], r.id == ^request_id)
  end

  defp authorized_to_access?(ctx, req) do
    admin?(ctx) || req.requested_by_user_id == ctx.user.id
  end

  defp execute_approved(ctx, req, opts) do
    case check_originating_token(req) do
      :ok ->
        approver_id = Keyword.get(opts, :approver_id)

        invoke_opts =
          [transport: :command, approved: true]
          |> then(fn o ->
            if approver_id, do: Keyword.put(o, :approver_id, approver_id), else: o
          end)

        case Operations.invoke(ctx, req.instance_id, req.operation_id, req.input, invoke_opts) do
          {:ok, _result, run} -> {:ok, run.id}
          {:download, _contents, _dl_opts, run} -> {:ok, run.id}
          {:error, _reason, run} when not is_nil(run) -> {:ok, run.id}
          _ -> {:error, "execution_failed"}
        end

      {:error, note} ->
        {:error, note}
    end
  end

  # Session approvals never carry a token — allow.
  defp check_originating_token(%{api_token_id: nil, agent_session_id: sid})
       when not is_nil(sid),
       do: :ok

  # External approval with no token: created before migration 010 or via a
  # non-MCP path. Reject so token association cannot be silently bypassed.
  defp check_originating_token(%{api_token_id: nil}),
    do: {:error, "no_token_association"}

  defp check_originating_token(%{api_token_id: token_id}) do
    if Identity.api_token_exists?(token_id),
      do: :ok,
      else: {:error, "originating_token_revoked"}
  end

  # Returns a safe error when an atomic claim produced 0 rows, distinguishing
  # "already resolved" from "not found / not authorized" without leaking existence.
  # An unauthorized caller gets :not_found regardless of whether the request exists.
  defp describe_failed_claim(ctx, request_id) do
    case Repo.get(ApprovalRequest, request_id) do
      nil ->
        {:error, :not_found}

      %{status: "pending"} ->
        # Shouldn't be reachable after a failed atomic claim, but treat as not found.
        {:error, :not_found}

      req ->
        if authorized_to_access?(ctx, req),
          do: {:error, {:already_resolved, req.status}},
          else: {:error, :not_found}
    end
  end
end
