defmodule Contexla.Platform.Intelligence.Sessions do
  @moduledoc "CRUD for agent sessions and their turns."

  import Ecto.Query, warn: false

  alias Contexla.Platform.Repo
  alias Contexla.Platform.Identity.{UserContext, User}
  alias Contexla.Platform.Intelligence.{Session, Turn, Turns}

  @spec create_session(UserContext.t(), map()) ::
          {:ok, Session.t()} | {:error, Ecto.Changeset.t()}
  def create_session(%UserContext{user: %User{} = user}, attrs) do
    %Session{}
    |> Session.changeset(Map.merge(attrs, %{user_id: user.id}))
    |> Repo.insert()
  end

  @spec list_sessions(UserContext.t(), keyword()) :: [Session.t()]
  def list_sessions(%UserContext{user: %User{} = user}, opts \\ []) do
    limit = Keyword.get(opts, :limit, 20)

    Session
    |> where([s], s.user_id == ^user.id and s.status == "active")
    |> order_by([s], desc: s.updated_at)
    |> limit(^limit)
    |> Repo.all()
  end

  @spec get_session(UserContext.t(), binary()) :: {:ok, Session.t()} | {:error, :not_found}
  def get_session(%UserContext{user: %User{} = user}, session_id) do
    user_id = user.id

    case Repo.get(Session, session_id) do
      %Session{user_id: ^user_id} = session -> {:ok, session}
      _ -> {:error, :not_found}
    end
  end

  @spec list_turns(binary()) :: [Turn.t()]
  def list_turns(session_id), do: Turns.list_for_session(session_id)

  @spec append_turn(binary(), String.t(), String.t()) ::
          {:ok, Turn.t()} | {:error, Ecto.Changeset.t()}
  def append_turn(session_id, role, content) do
    %Turn{}
    |> Turn.changeset(%{
      agent_session_id: session_id,
      role: role,
      content: content,
      status: "completed"
    })
    |> Repo.insert()
  end

  @doc """
  Inserts a completed user turn and a pending assistant turn in a single transaction.
  The partial unique index on (agent_session_id) WHERE role='assistant' AND status='pending'
  prevents two pending assistant turns from existing at once.
  """
  @spec begin_response(binary(), String.t()) ::
          {:ok, {Turn.t(), Turn.t()}} | {:error, :already_pending} | {:error, term()}
  def begin_response(session_id, user_content) do
    result =
      Repo.transaction(fn ->
        user_turn =
          %Turn{}
          |> Turn.changeset(%{
            agent_session_id: session_id,
            role: "user",
            content: user_content,
            status: "completed"
          })
          |> Repo.insert!()

        case %Turn{}
             |> Turn.changeset(%{
               agent_session_id: session_id,
               role: "assistant",
               status: "pending"
             })
             |> Repo.insert() do
          {:ok, assistant_turn} -> {user_turn, assistant_turn}
          {:error, _changeset} -> Repo.rollback(:already_pending)
        end
      end)

    case result do
      {:ok, {u, a}} -> {:ok, {u, a}}
      {:error, :already_pending} -> {:error, :already_pending}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Creates a placeholder turn in pending status. Call complete_turn/2 when the response is ready."
  @spec begin_turn(binary(), String.t()) :: {:ok, Turn.t()} | {:error, Ecto.Changeset.t()}
  def begin_turn(session_id, role) do
    %Turn{}
    |> Turn.changeset(%{agent_session_id: session_id, role: role, status: "pending"})
    |> Repo.insert()
  end

  @doc "Conditionally marks a pending turn as completed. Returns :already_resolved if the turn was already terminal."
  @spec complete_turn(binary(), String.t()) :: {:ok, Turn.t()} | {:error, term()}
  def complete_turn(turn_id, content) do
    now = DateTime.utc_now(:second)

    case Repo.update_all(
           from(t in Turn, where: t.id == ^turn_id and t.status == "pending"),
           set: [status: "completed", content: content, updated_at: now]
         ) do
      {1, _} ->
        {:ok, Repo.get!(Turn, turn_id)}

      {0, _} ->
        case Repo.get(Turn, turn_id) do
          nil -> {:error, :not_found}
          _ -> {:error, :already_resolved}
        end
    end
  end

  @doc "Conditionally marks a pending turn as interrupted. Returns :already_resolved if the turn was already terminal."
  @spec interrupt_turn(binary(), String.t()) :: {:ok, Turn.t()} | {:error, term()}
  def interrupt_turn(turn_id, content) do
    now = DateTime.utc_now(:second)

    case Repo.update_all(
           from(t in Turn, where: t.id == ^turn_id and t.status == "pending"),
           set: [status: "interrupted", content: content, updated_at: now]
         ) do
      {1, _} ->
        {:ok, Repo.get!(Turn, turn_id)}

      {0, _} ->
        case Repo.get(Turn, turn_id) do
          nil -> {:error, :not_found}
          _ -> {:error, :already_resolved}
        end
    end
  end

  @doc "Returns the most recent pending assistant turn for the session, or nil if none."
  @spec get_pending_assistant_turn(binary()) :: Turn.t() | nil
  def get_pending_assistant_turn(session_id) do
    Turn
    |> where(
      [t],
      t.agent_session_id == ^session_id and t.role == "assistant" and t.status == "pending"
    )
    |> order_by([t], desc: t.inserted_at)
    |> limit(1)
    |> Repo.one()
  end

  @spec set_title(Session.t(), String.t()) :: {:ok, Session.t()} | {:error, Ecto.Changeset.t()}
  def set_title(%Session{} = session, title) do
    session
    |> Session.changeset(%{title: title})
    |> Repo.update()
  end

  @spec archive_session(UserContext.t(), binary()) :: {:ok, Session.t()} | {:error, term()}
  def archive_session(%UserContext{} = ctx, session_id) do
    with {:ok, session} <- get_session(ctx, session_id) do
      session |> Session.changeset(%{status: "archived"}) |> Repo.update()
    end
  end
end
