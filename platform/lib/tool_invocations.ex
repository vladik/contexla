defmodule Contexla.Platform.ToolInvocations do
  alias Contexla.Platform.Repo
  alias Contexla.Platform.ToolInvocations.Invocation

  def create(attrs) do
    %Invocation{}
    |> Invocation.create_changeset(attrs)
    |> Repo.insert()
  end

  def fetch_by_id(id) do
    case Repo.get(Invocation, id) do
      nil -> {:error, :not_found}
      inv -> {:ok, inv}
    end
  end

  def mark_running(id) do
    with {:ok, inv} <- fetch_by_id(id) do
      inv
      |> Invocation.status_changeset(:running, %{started_at: DateTime.utc_now(:second)})
      |> Repo.update()
    end
  end

  def complete(id, {:ok, output}) when is_map(output) do
    with {:ok, inv} <- fetch_by_id(id) do
      inv
      |> Invocation.status_changeset(:succeeded, %{
           output: output,
           completed_at: DateTime.utc_now(:second)
         })
      |> Repo.update()
    end
  end

  def complete(id, {:error, reason}) do
    with {:ok, inv} <- fetch_by_id(id) do
      inv
      |> Invocation.status_changeset(:failed, %{
           error: %{"reason" => inspect(reason)},
           completed_at: DateTime.utc_now(:second)
         })
      |> Repo.update()
    end
  end
end
