defmodule Contexla.Platform.Tools do
  alias Contexla.Platform.Tools.Invocations

  def create(attrs), do: Invocations.insert(attrs)

  def fetch_by_id(id), do: Invocations.get_by_id(id)

  def mark_running(id) do
    with {:ok, inv} <- Invocations.get_by_id(id) do
      Invocations.update(inv, :running, %{started_at: DateTime.utc_now(:second)})
    end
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
