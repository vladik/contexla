defmodule Contexla.Applications.Sdk.Queue do
  @moduledoc """
  Job enqueueing helpers for use in Application workers.

  Injected automatically by `use Contexla.Applications.Sdk.Worker` — no explicit
  alias needed in worker modules.

  ## Transactional insertion

  Use `in_multi/3` and `enqueue_all_in_multi/3` to insert jobs inside an
  `Ecto.Multi` transaction. The job is only persisted if the full transaction
  commits — Oban retries the current job if it rolls back.

      Ecto.Multi.new()
      |> Ecto.Multi.run(:save, fn _, _ -> save(id, result) end)
      |> Queue.in_multi(:next, NextWorker.new(%{"record_id" => id}))
      |> Runtime.repo!().transaction()
      |> Worker.normalize_transaction()

  ## Fire-and-forget

  Use `enqueue/1` for jobs that do not need transactional guarantees:

      Queue.enqueue(NotifyWorker.new(%{"record_id" => id}))
  """

  @compile {:no_warn_undefined, [Contexla.Platform.Background.Queue]}

  defdelegate in_multi(multi, name, job), to: Contexla.Platform.Background.Queue
  defdelegate enqueue_all_in_multi(multi, name, jobs), to: Contexla.Platform.Background.Queue
  defdelegate enqueue(job), to: Contexla.Platform.Background.Queue
end
