defmodule Contexla.Platform.AuditLog.Entries do
  import Ecto.Query, warn: false

  alias Contexla.Platform.AuditLog.Entry
  alias Contexla.Platform.Repo

  def insert(attrs) do
    %Entry{}
    |> Entry.create_changeset(attrs)
    |> Repo.insert()
  end

  def list_recent(limit) when is_integer(limit) and limit > 0 do
    Entry
    |> order_by([e], desc: e.sequence)
    |> limit(^limit)
    |> preload([:actor_user, :application_instance])
    |> Repo.all()
  end

  def list_for_instance(instance_id) do
    Entry
    |> where([e], e.application_instance_id == ^instance_id)
    |> order_by([e], desc: e.sequence)
    |> Repo.all()
  end
end
