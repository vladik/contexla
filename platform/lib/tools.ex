defmodule Contexla.Platform.Tools do
  @moduledoc """
  Public facade for tool invocation lifecycle management.

  Tools are registered packages that execute discrete tasks on behalf of
  Application Instances. Each invocation is tracked through its lifecycle:
  pending → running → succeeded | failed.
  """

  alias Contexla.Platform.Tools.{Invocation, Invocations}

  def create(attrs), do: Invocations.insert(attrs)

  def fetch_by_id(id), do: Invocations.get_by_id(id)

  def mark_running(%Invocation{} = inv) do
    Invocations.update(inv, :running, %{started_at: DateTime.utc_now(:second)})
  end

  def complete(id, {:ok, output}) when is_map(output) do
    with {:ok, inv} <- Invocations.get_by_id(id) do
      Invocations.update(inv, :succeeded, %{output: output, completed_at: DateTime.utc_now(:second)})
    end
  end

  def complete(id, {:error, reason}) do
    with {:ok, inv} <- Invocations.get_by_id(id) do
      Invocations.update(inv, :failed, %{
        error: %{"reason" => inspect(reason)},
        completed_at: DateTime.utc_now(:second)
      })
    end
  end
end
