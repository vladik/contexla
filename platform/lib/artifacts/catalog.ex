defmodule Contexla.Platform.Artifacts.Catalog do
  import Ecto.Query, warn: false

  alias Contexla.Platform.Artifacts.Artifact
  alias Contexla.Platform.Repo

  def get_by_id(id) do
    case Repo.get(Artifact, id) do
      nil -> {:error, :not_found}
      artifact -> {:ok, artifact}
    end
  end

  def list_for_instance(instance_id) do
    Artifact
    |> where([a], a.application_instance_id == ^instance_id)
    |> where([a], a.kind != "tool_input")
    |> order_by([a], desc: a.inserted_at)
    |> Repo.all()
  end

  def get_dedup(instance_id, kind, sha256) do
    Repo.get_by(Artifact,
      application_instance_id: instance_id,
      kind: kind,
      sha256: sha256
    )
  end

  def insert(changeset), do: Repo.insert(changeset)
end
