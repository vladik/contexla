defmodule Contexla.Platform.AuditLog do
  @moduledoc "Append-only audit records for platform lifecycle and security actions."

  import Ecto.Query, warn: false

  alias Contexla.Platform.Accounts.{Scope, User}
  alias Contexla.Platform.AuditLog.Entry
  alias Contexla.Platform.Repo

  @spec record(Scope.t(), map()) :: {:ok, Entry.t()} | {:error, Ecto.Changeset.t()}
  def record(%Scope{user: %User{} = user}, attrs) when is_map(attrs) do
    attrs = Map.put(attrs, :actor_user_id, user.id)

    %Entry{}
    |> Entry.create_changeset(attrs)
    |> Repo.insert()
  end

  @spec record_system(map()) :: {:ok, Entry.t()} | {:error, Ecto.Changeset.t()}
  def record_system(attrs) when is_map(attrs) do
    %Entry{}
    |> Entry.create_changeset(attrs)
    |> Repo.insert()
  end

  @spec list_recent(Scope.t(), pos_integer()) :: [Entry.t()]
  def list_recent(%Scope{user: %User{}}, limit) when is_integer(limit) and limit > 0 do
    Entry
    |> order_by([entry], desc: entry.sequence)
    |> limit(^limit)
    |> preload([:actor_user, :application_instance])
    |> Repo.all()
  end

  @spec list_for_instance(Scope.t(), Ecto.UUID.t()) :: [Entry.t()]
  def list_for_instance(%Scope{user: %User{}}, instance_id) do
    Entry
    |> where([entry], entry.application_instance_id == ^instance_id)
    |> order_by([entry], desc: entry.sequence)
    |> Repo.all()
  end
end
