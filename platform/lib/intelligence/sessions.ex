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
    |> Turn.changeset(%{agent_session_id: session_id, role: role, content: content})
    |> Repo.insert()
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
