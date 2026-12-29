defmodule Contexla.Platform.Execution.Queue do
  @moduledoc "Enqueue Oban jobs without importing Oban directly."

  defdelegate enqueue(changeset), to: Oban, as: :insert
  defdelegate enqueue_all(changesets), to: Oban, as: :insert_all

  def in_multi(multi, name, changeset), do: Oban.insert(multi, name, changeset)
  def enqueue_in_multi(multi, name, changeset), do: Oban.insert(multi, name, changeset)
  def enqueue_all_in_multi(multi, name, changesets), do: Oban.insert_all(multi, name, changesets)
end
