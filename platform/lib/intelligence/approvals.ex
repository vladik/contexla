defmodule Contexla.Platform.Intelligence.Approvals do
  @moduledoc "CRUD and resolution for agent approval requests."

  import Ecto.Query, warn: false

  alias Contexla.Platform.{Operations, Repo}
  alias Contexla.Platform.Identity.{UserContext, User}
  alias Contexla.Platform.Intelligence.ApprovalRequest

  @spec create_request(map()) :: {:ok, ApprovalRequest.t()} | {:error, Ecto.Changeset.t()}
  def create_request(attrs) do
    %ApprovalRequest{}
    |> ApprovalRequest.changeset(attrs)
    |> Repo.insert()
  end

  @spec count_pending() :: non_neg_integer()
  def count_pending do
    ApprovalRequest
    |> where([r], r.status == "pending")
    |> Repo.aggregate(:count)
  end

  @spec list_pending() :: [ApprovalRequest.t()]
  def list_pending do
    ApprovalRequest
    |> where([r], r.status == "pending")
    |> order_by([r], asc: r.inserted_at)
    |> Repo.all()
  end

  @spec list_resolved(keyword()) :: [ApprovalRequest.t()]
  def list_resolved(opts \\ []) do
    limit = Keyword.get(opts, :limit, 20)

    ApprovalRequest
    |> where([r], r.status in ["approved", "rejected"])
    |> order_by([r], desc: r.resolved_at)
    |> limit(^limit)
    |> Repo.all()
  end

  @spec get_request(binary()) :: {:ok, ApprovalRequest.t()} | {:error, :not_found}
  def get_request(request_id) do
    case Repo.get(ApprovalRequest, request_id) do
      nil -> {:error, :not_found}
      req -> {:ok, req}
    end
  end

  @spec approve(UserContext.t(), binary()) :: {:ok, ApprovalRequest.t()} | {:error, term()}
  def approve(%UserContext{user: %User{} = user}, request_id) do
    with {:ok, %ApprovalRequest{status: "pending"} = req} <- get_request(request_id) do
      ctx = Contexla.Platform.Identity.UserContext.for_user(user)

      run_id =
        case Operations.invoke(ctx, req.instance_id, req.operation_id, req.input,
               transport: :command,
               approved: true
             ) do
          {:ok, _result, run} -> run.id
          {:download, _contents, _opts, run} -> run.id
          {:error, _reason, run} -> run.id
          _ -> nil
        end

      req
      |> ApprovalRequest.changeset(%{
        status: "approved",
        resolved_by_user_id: user.id,
        resolved_at: DateTime.utc_now(:second),
        run_id: run_id
      })
      |> Repo.update()
    else
      {:ok, %ApprovalRequest{status: status}} -> {:error, {:already_resolved, status}}
      {:error, _} = error -> error
    end
  end

  @spec reject(UserContext.t(), binary()) :: {:ok, ApprovalRequest.t()} | {:error, term()}
  def reject(%UserContext{user: %User{} = user}, request_id) do
    with {:ok, %ApprovalRequest{status: "pending"} = req} <- get_request(request_id) do
      req
      |> ApprovalRequest.changeset(%{
        status: "rejected",
        resolved_by_user_id: user.id,
        resolved_at: DateTime.utc_now(:second)
      })
      |> Repo.update()
    else
      {:ok, %ApprovalRequest{status: status}} -> {:error, {:already_resolved, status}}
      {:error, _} = error -> error
    end
  end
end
