defmodule Contexla.Platform.Tools.Invocations do
  @moduledoc "Persistence layer for Tool invocation records."

  alias Contexla.Platform.Tools.Invocation
  alias Contexla.Platform.Repo

  def insert(attrs) do
    %Invocation{}
    |> Invocation.create_changeset(attrs)
    |> Repo.insert()
  end

  def get_by_id(id) do
    case Repo.get(Invocation, id) do
      nil -> {:error, :not_found}
      inv -> {:ok, inv}
    end
  end

  def update(inv, status, extra \\ %{}) do
    inv
    |> Invocation.status_changeset(status, extra)
    |> Repo.update()
  end
end
