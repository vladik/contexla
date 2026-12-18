defmodule Contexla.Platform.Intelligence.Sessions do
  @moduledoc "CRUD for agent sessions and their turns."

  import Ecto.Query

  alias Contexla.Platform.Repo
  alias Contexla.Platform.Accounts.{Scope, User}
  alias Contexla.Platform.Intelligence.Sessions.{Session, Turn}

  @doc "Creates a new session for the user."
  @spec create_session(Scope.t(), map()) :: {:ok, Session.t()} | {:error, Ecto.Changeset.t()}
  def create_session(%Scope{user: %User{} = user}, attrs) do
    %Session{}
    |> Session.changeset(Map.merge(attrs, %{user_id: user.id}))
    |> Repo.insert()
  end

  @doc "Lists sessions for the user, most recently updated first."
  @spec list_sessions(Scope.t(), keyword()) :: [Session.t()]
  def list_sessions(%Scope{user: %User{} = user}, opts \\ []) do
    limit = Keyword.get(opts, :limit, 20)

    Session
    |> where([s], s.user_id == ^user.id and s.status == "active")
    |> order_by([s], desc: s.updated_at)
    |> limit(^limit)
    |> Repo.all()
  end

  @doc "Gets a session by id, returning error if not owned by the user."
  @spec get_session(Scope.t(), binary()) :: {:ok, Session.t()} | {:error, :not_found}
  def get_session(%Scope{user: %User{} = user}, session_id) do
    user_id = user.id

    case Repo.get(Session, session_id) do
      %Session{user_id: ^user_id} = session -> {:ok, session}
      _ -> {:error, :not_found}
    end
  end

  @doc "Lists turns for a session in insertion order."
  @spec list_turns(binary()) :: [Turn.t()]
  def list_turns(session_id) do
    Turn
    |> where([t], t.agent_session_id == ^session_id)
    |> order_by([t], asc: t.inserted_at)
    |> Repo.all()
  end

  @doc "Appends a turn to a session."
  @spec append_turn(binary(), String.t(), String.t()) ::
          {:ok, Turn.t()} | {:error, Ecto.Changeset.t()}
  def append_turn(session_id, role, content) do
    %Turn{}
    |> Turn.changeset(%{agent_session_id: session_id, role: role, content: content})
    |> Repo.insert()
  end

  @doc "Sets the session title (called after the first user message)."
  @spec set_title(Session.t(), String.t()) ::
          {:ok, Session.t()} | {:error, Ecto.Changeset.t()}
  def set_title(%Session{} = session, title) do
    session
    |> Session.changeset(%{title: title})
    |> Repo.update()
  end

  @doc "Archives a session."
  @spec archive_session(Scope.t(), binary()) :: {:ok, Session.t()} | {:error, term()}
  def archive_session(%Scope{user: %User{}} = scope, session_id) do
    with {:ok, session} <- get_session(scope, session_id) do
      session |> Session.changeset(%{status: "archived"}) |> Repo.update()
    end
  end
end
