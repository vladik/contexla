defmodule Contexla.Platform.AuditLog do
  @moduledoc "Append-only audit records for platform lifecycle and security actions."

  alias Contexla.Platform.Identity.{UserContext, User}
  alias Contexla.Platform.AuditLog.{Entries, Entry}

  @spec record(UserContext.t(), map()) :: {:ok, Entry.t()} | {:error, Ecto.Changeset.t()}
  def record(%UserContext{user: %User{} = user}, attrs) when is_map(attrs) do
    attrs = Map.put(attrs, :actor_user_id, user.id)
    Entries.insert(attrs)
  end

  @spec record_system(map()) :: {:ok, Entry.t()} | {:error, Ecto.Changeset.t()}
  def record_system(attrs) when is_map(attrs), do: Entries.insert(attrs)

  @spec list_recent(UserContext.t(), pos_integer()) :: [Entry.t()]
  def list_recent(%UserContext{user: %User{}}, limit) when is_integer(limit) and limit > 0 do
    Entries.list_recent(limit)
  end

  @spec list_for_instance(UserContext.t(), Ecto.UUID.t()) :: [Entry.t()]
  def list_for_instance(%UserContext{user: %User{}}, instance_id) do
    Entries.list_for_instance(instance_id)
  end
end
