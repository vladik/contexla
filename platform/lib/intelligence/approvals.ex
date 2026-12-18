defmodule Contexla.Platform.Intelligence.Approvals do
  @moduledoc "CRUD and resolution for agent approval requests."

  import Ecto.Query

  alias Contexla.Platform.{Repo, OperationRuns}
  alias Contexla.Platform.Accounts.{Scope, User}
  alias Contexla.Platform.Intelligence.Approvals.Request

  @doc "Creates a pending approval request."
  @spec create_request(map()) ::
          {:ok, Request.t()} | {:error, Ecto.Changeset.t()}
  def create_request(attrs) do
    %Request{}
    |> Request.changeset(attrs)
    |> Repo.insert()
  end

  @doc "Lists pending approval requests, most recent first."
  @spec list_pending() :: [Request.t()]
  def list_pending do
    Request
    |> where([r], r.status == "pending")
    |> order_by([r], asc: r.inserted_at)
    |> Repo.all()
  end

  @doc "Lists recently resolved requests (approved or rejected)."
  @spec list_resolved(keyword()) :: [Request.t()]
  def list_resolved(opts \\ []) do
    limit = Keyword.get(opts, :limit, 20)

    Request
    |> where([r], r.status in ["approved", "rejected"])
    |> order_by([r], desc: r.resolved_at)
    |> limit(^limit)
    |> Repo.all()
  end

  @doc "Fetches a request by id."
  @spec get_request(binary()) :: {:ok, Request.t()} | {:error, :not_found}
  def get_request(request_id) do
    case Repo.get(Request, request_id) do
      nil -> {:error, :not_found}
      req -> {:ok, req}
    end
  end

  @doc "Approves a pending request, invokes the operation, and stores the run_id."
  @spec approve(Scope.t(), binary()) :: {:ok, Request.t()} | {:error, term()}
  def approve(%Scope{user: %User{} = user}, request_id) do
    with {:ok, %Request{status: "pending"} = req} <- get_request(request_id) do
      scope = Contexla.Platform.Accounts.Scope.for_user(user)

      run_id =
        case OperationRuns.invoke(scope, req.instance_id, req.operation_id, req.input,
               transport: :command,
               approved: true
             ) do
          {:ok, _result, run} -> run.id
          {:download, _contents, _opts, run} -> run.id
          {:error, _reason, run} -> run.id
          _ -> nil
        end

      req
      |> Request.changeset(%{
        status: "approved",
        resolved_by_user_id: user.id,
        resolved_at: DateTime.utc_now(:second),
        run_id: run_id
      })
      |> Repo.update()
    else
      {:ok, %Request{status: status}} ->
        {:error, {:already_resolved, status}}

      {:error, _} = error ->
        error
    end
  end

  @doc "Rejects a pending request."
  @spec reject(Scope.t(), binary()) :: {:ok, Request.t()} | {:error, term()}
  def reject(%Scope{user: %User{} = user}, request_id) do
    with {:ok, %Request{status: "pending"} = req} <- get_request(request_id) do
      req
      |> Request.changeset(%{
        status: "rejected",
        resolved_by_user_id: user.id,
        resolved_at: DateTime.utc_now(:second)
      })
      |> Repo.update()
    else
      {:ok, %Request{status: status}} -> {:error, {:already_resolved, status}}
      {:error, _} = error -> error
    end
  end
end
