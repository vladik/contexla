defmodule Contexla.Platform.Background.Queue do
  @moduledoc "Enqueue Oban jobs without importing Oban directly."

  defdelegate enqueue(changeset), to: Oban, as: :insert
  defdelegate enqueue_all(changesets), to: Oban, as: :insert_all

  @doc "Adds an Oban job insertion to an `Ecto.Multi` pipeline."
  def in_multi(multi, name, changeset), do: Oban.insert(multi, name, changeset)
end
