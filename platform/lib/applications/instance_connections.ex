defmodule Contexla.Platform.Applications.InstanceConnections do
  @moduledoc """
  Tracks which Connections an Application Instance is authorized to use.

  Connections are installation-level platform resources. An Instance must have an
  explicit assignment before it can call connection_read/write through the
  Applications.Services boundary. System/background calls (nil instance_id) bypass
  this check.

  Assignments are automatically cleaned up when either the Instance or the Connection
  is deleted (FK on_delete: :delete_all in migration 20261229000006).
  """

  import Ecto.Query

  alias Contexla.Platform.Repo
  alias Contexla.Platform.Applications.InstanceConnectionAssignment

  @spec assigned?(binary(), binary()) :: boolean()
  def assigned?(instance_id, connection_id) do
    Repo.exists?(
      from a in InstanceConnectionAssignment,
        where: a.instance_id == ^instance_id and a.connection_id == ^connection_id
    )
  end

  @spec assign(binary(), binary()) :: :ok | {:error, term()}
  def assign(instance_id, connection_id) do
    result =
      Repo.insert(
        %InstanceConnectionAssignment{instance_id: instance_id, connection_id: connection_id},
        on_conflict: :nothing,
        conflict_target: [:instance_id, :connection_id]
      )

    case result do
      {:ok, _} -> :ok
      {:error, cs} -> {:error, cs}
    end
  end

  @spec unassign(binary(), binary()) :: :ok
  def unassign(instance_id, connection_id) do
    Repo.delete_all(
      from a in InstanceConnectionAssignment,
        where: a.instance_id == ^instance_id and a.connection_id == ^connection_id
    )

    :ok
  end

  @spec list_for_instance(binary()) :: [binary()]
  def list_for_instance(instance_id) do
    Repo.all(
      from a in InstanceConnectionAssignment,
        where: a.instance_id == ^instance_id,
        select: a.connection_id
    )
  end

  @spec list_for_connection(binary()) :: [binary()]
  def list_for_connection(connection_id) do
    Repo.all(
      from a in InstanceConnectionAssignment,
        where: a.connection_id == ^connection_id,
        select: a.instance_id
    )
  end
end
