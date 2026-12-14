defmodule Contexla.Platform.AgentSessions do
  @moduledoc "CRUD for agent sessions and their turns."

  import Ecto.Query

  alias Contexla.Platform.Repo
  alias Contexla.Platform.Accounts.{Scope, User}
  alias Contexla.Platform.AgentSessions.{AgentSession, AgentTurn}

  @doc "Creates a new session for the user."
  @spec create_session(Scope.t(), map()) :: {:ok, AgentSession.t()} | {:error, Ecto.Changeset.t()}
  def create_session(%Scope{user: %User{} = user}, attrs) do
    %AgentSession{}
    |> AgentSession.changeset(Map.merge(attrs, %{user_id: user.id}))
    |> Repo.insert()
  end

  @doc "Lists sessions for the user, most recently updated first."
  @spec list_sessions(Scope.t(), keyword()) :: [AgentSession.t()]
  def list_sessions(%Scope{user: %User{} = user}, opts \\ []) do
    limit = Keyword.get(opts, :limit, 20)

    AgentSession
    |> where([s], s.user_id == ^user.id and s.status == "active")
    |> order_by([s], desc: s.updated_at)
    |> limit(^limit)
    |> Repo.all()
  end

  @doc "Gets a session by id, returning error if not owned by the user."
  @spec get_session(Scope.t(), binary()) :: {:ok, AgentSession.t()} | {:error, :not_found}
  def get_session(%Scope{user: %User{} = user}, session_id) do
    user_id = user.id

    case Repo.get(AgentSession, session_id) do
      %AgentSession{user_id: ^user_id} = session -> {:ok, session}
      _ -> {:error, :not_found}
    end
  end

  @doc "Lists turns for a session in insertion order."
  @spec list_turns(binary()) :: [AgentTurn.t()]
  def list_turns(session_id) do
    AgentTurn
    |> where([t], t.agent_session_id == ^session_id)
    |> order_by([t], asc: t.inserted_at)
    |> Repo.all()
  end

  @doc "Appends a turn to a session."
  @spec append_turn(binary(), String.t(), String.t()) ::
          {:ok, AgentTurn.t()} | {:error, Ecto.Changeset.t()}
  def append_turn(session_id, role, content) do
    %AgentTurn{}
    |> AgentTurn.changeset(%{agent_session_id: session_id, role: role, content: content})
    |> Repo.insert()
  end

  @doc "Sets the session title (called after the first user message)."
  @spec set_title(AgentSession.t(), String.t()) ::
          {:ok, AgentSession.t()} | {:error, Ecto.Changeset.t()}
  def set_title(%AgentSession{} = session, title) do
    session
    |> AgentSession.changeset(%{title: title})
    |> Repo.update()
  end

  @doc "Archives a session."
  @spec archive_session(Scope.t(), binary()) :: {:ok, AgentSession.t()} | {:error, term()}
  def archive_session(%Scope{user: %User{}} = scope, session_id) do
    with {:ok, session} <- get_session(scope, session_id) do
      session |> AgentSession.changeset(%{status: "archived"}) |> Repo.update()
    end
  end
end
