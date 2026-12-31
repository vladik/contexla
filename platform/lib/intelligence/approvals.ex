defmodule Contexla.Platform.Intelligence.Approvals do
  @moduledoc "CRUD and resolution for agent approval requests."

  import Ecto.Query, warn: false

  alias Contexla.Platform.{Operations, Repo}
  alias Contexla.Platform.Identity.{UserContext, User}
  alias Contexla.Platform.Intelligence.ApprovalRequest

  # --- Write ---

  @spec create_request(UserContext.t(), map()) :: {:ok, ApprovalRequest.t()} | {:error, Ecto.Changeset.t()}
  def create_request(%UserContext{user: user} = _ctx, attrs) do
    %ApprovalRequest{}
    |> ApprovalRequest.changeset(Map.put(attrs, :requested_by_user_id, user.id))
    |> Repo.insert()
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

        # Execute as the original requester, not the approver. If the requester no
        # longer exists, record the approval decision but skip execution.
        run_id =
          case Repo.get(User, claimed_req.requested_by_user_id) do
            nil ->
              nil

            requester ->
              invoke_ctx = UserContext.for_user(requester)
              execute_approved(invoke_ctx, claimed_req)
          end

        if run_id do
          Repo.update_all(
            from(r in ApprovalRequest, where: r.id == ^claimed_req.id),
            set: [run_id: run_id]
          )
        end

        {:ok, %{claimed_req | run_id: run_id}}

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
        {:ok, Repo.get!(ApprovalRequest, request_id)}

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

  @spec list_pending(UserContext.t()) :: [ApprovalRequest.t()]
  def list_pending(%UserContext{} = ctx) do
    base_pending_query(ctx)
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

  @spec get_request(UserContext.t(), binary()) :: {:ok, ApprovalRequest.t()} | {:error, :not_found}
  def get_request(%UserContext{} = ctx, request_id) do
    case Repo.get(ApprovalRequest, request_id) do
      nil -> {:error, :not_found}
      %ApprovalRequest{} = req -> if authorized_to_access?(ctx, req), do: {:ok, req}, else: {:error, :not_found}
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

  defp execute_approved(ctx, req) do
    case Operations.invoke(ctx, req.instance_id, req.operation_id, req.input,
           transport: :command,
           approved: true
         ) do
      {:ok, _result, run} -> run.id
      {:download, _contents, _opts, run} -> run.id
      {:error, _reason, run} when not is_nil(run) -> run.id
      _ -> nil
    end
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
