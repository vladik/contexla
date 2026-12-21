defmodule Contexla.Platform.Background.JobAdmin do
  import Ecto.Query

  alias Contexla.Platform.Repo

  @spec list_jobs(String.t()) :: [Oban.Job.t()]
  def list_jobs(state) when state in ~w(retryable discarded) do
    from(j in Oban.Job,
      where: j.state == ^state,
      order_by: [desc: j.attempted_at],
      limit: 100
    )
    |> Repo.all()
  end

  @spec get_job(integer()) :: Oban.Job.t() | nil
  def get_job(id), do: Repo.get(Oban.Job, id)

  @spec retry_job(Oban.Job.t()) :: :ok
  def retry_job(%Oban.Job{} = job) do
    Oban.retry_job(job)
    :ok
  end

  @spec delete_job(Oban.Job.t()) :: {:ok, Oban.Job.t()} | {:error, Ecto.Changeset.t()}
  def delete_job(%Oban.Job{} = job), do: Repo.delete(job)
end
