defmodule Contexla.Applications.Sdk.Worker do
  @moduledoc """
  Patterns and helpers for Oban workers in Contexla applications.

  Oban workers support two multi-job execution patterns: **linear chain** and
  **fan-out + aggregate**. Both pass state through the database — job args
  carry only IDs, never large data.

  ---

  ## Pattern 1: Linear chain

  Jobs run in strict sequence. Each job saves its output to the database, then
  inserts the next job. The next job reads from the database — not from job args.

      ExtractWorker → OcrWorker → ValidateWorker → final report

  ### When to use

  - Steps must run in order and each depends on the previous step's output
  - Each step is expensive or slow (OCR, API calls, ML inference, file processing)
  - A later failure should not re-run earlier completed steps
  - Each step needs its own retry budget and timeout

  ### Example — PDF accessibility check

      defmodule MyApp.Workers.ExtractWorker do
        use Oban.Worker, queue: :pdf, max_attempts: 3

        alias Contexla.Applications.Sdk.{Runtime, Worker}

        def perform(%Oban.Job{args: %{"record_id" => id}}) do
          with {:ok, image_paths} <- extract_images(id) do
            Ecto.Multi.new()
            |> Ecto.Multi.run(:save, fn _, _ -> save_image_paths(id, image_paths) end)
            |> Oban.insert(:next, OcrWorker.new(%{"record_id" => id}))
            |> Runtime.repo!().transaction()
            |> Worker.normalize_transaction()
          end
        end
      end

      defmodule MyApp.Workers.OcrWorker do
        use Oban.Worker, queue: :ocr, max_attempts: 10

        alias Contexla.Applications.Sdk.{Runtime, Worker}

        def perform(%Oban.Job{args: %{"record_id" => id}}) do
          image_paths = load_image_paths(id)   # reads what ExtractWorker saved

          with {:ok, colors} <- run_ocr(image_paths) do
            Ecto.Multi.new()
            |> Ecto.Multi.run(:save, fn _, _ -> save_colors(id, colors) end)
            |> Oban.insert(:next, ValidateWorker.new(%{"record_id" => id}))
            |> Runtime.repo!().transaction()
            |> Worker.normalize_transaction()
          end
        end
      end

      defmodule MyApp.Workers.ValidateWorker do
        use Oban.Worker, queue: :default, max_attempts: 3

        def perform(%Oban.Job{args: %{"record_id" => id}}) do
          colors = load_colors(id)              # reads what OcrWorker saved

          with {:ok, report} <- validate_accessibility(colors) do
            save_report(id, report)             # final step — no next job
          end
        end
      end

  ### How chaining works

  - `Ecto.Multi` groups the state save and next job insertion into one Postgres
    transaction. If the transaction fails, neither commits — Oban retries the
    current job. The next job is never inserted until the current step succeeds.
  - Each job reads its inputs from the database using the `record_id`. If a job
    retries, it re-reads the latest state — it never re-runs earlier jobs.
  - The final job has no `Oban.insert` — it just saves the result and returns `:ok`.

  ### Failure behavior

  If `OcrWorker` exhausts its retries:
  - `ValidateWorker` is never inserted
  - The record stays in a partial state in the database
  - You can query which step failed by checking which table has no row for that `record_id`

  ---

  ## Pattern 2: Fan-out and aggregate

  One job splits work into many parallel jobs. Each parallel job saves its result
  and atomically increments a shared counter. The last job to finish inserts the
  aggregator.

      SplitWorker
        ├─ OcrWorker(page_1)  ─┐
        ├─ OcrWorker(page_2)   ├─ last one inserts AggregateWorker
        └─ OcrWorker(page_3)  ─┘
              └─ AggregateWorker → final report

  ### When to use

  - Work can be split into independent chunks (one page per job, one file per job)
  - Chunks can run in parallel across Oban's worker pool
  - All chunks must complete before producing a final result

  ### Requires a progress counter in your database

  Add two columns to the table that tracks your run:

      add :jobs_total,     :integer
      add :jobs_completed, :integer, default: 0

  ### Example — parallel OCR per page

      defmodule MyApp.Workers.SplitWorker do
        use Oban.Worker, queue: :default, max_attempts: 3

        alias Contexla.Applications.Sdk.{Runtime, Worker}

        def perform(%Oban.Job{args: %{"record_id" => id}}) do
          with {:ok, pages} <- extract_pages(id) do
            jobs = Enum.map(pages, fn page ->
              OcrWorker.new(%{"record_id" => id, "page" => page})
            end)

            Ecto.Multi.new()
            |> Ecto.Multi.run(:counter, fn _, _ -> set_jobs_total(id, length(pages)) end)
            |> Oban.insert_all(:jobs, jobs)
            |> Runtime.repo!().transaction()
            |> Worker.normalize_transaction()
          end
        end
      end

      defmodule MyApp.Workers.OcrWorker do
        use Oban.Worker, queue: :ocr, max_attempts: 10

        alias Contexla.Applications.Sdk.{Runtime, Worker}

        def perform(%Oban.Job{args: %{"record_id" => id, "page" => page}}) do
          with {:ok, colors} <- run_ocr(id, page) do
            Ecto.Multi.new()
            |> Ecto.Multi.run(:save,  fn _, _             -> save_page_colors(id, page, colors) end)
            |> Ecto.Multi.run(:count, fn _, _             -> increment_completed(id) end)
            |> Ecto.Multi.run(:next,  fn _, %{count: row} ->
                 if row.jobs_completed == row.jobs_total do
                   Oban.insert(AggregateWorker.new(%{"record_id" => id}))
                 else
                   {:ok, :not_last}
                 end
               end)
            |> Runtime.repo!().transaction()
            |> Worker.normalize_transaction()
          end
        end
      end

      defmodule MyApp.Workers.AggregateWorker do
        use Oban.Worker, queue: :default, max_attempts: 3

        def perform(%Oban.Job{args: %{"record_id" => id}}) do
          all_colors = load_all_page_colors(id)

          with {:ok, report} <- validate_accessibility(all_colors) do
            save_report(id, report)
          end
        end
      end

  ### How fan-out works

  - `SplitWorker` inserts all `OcrWorker` jobs at once via `Oban.insert_all/3`
    and sets the counter total — both in one transaction.
  - Each `OcrWorker` atomically saves its result, increments the counter, and
    checks if it was the last one. The check and the `AggregateWorker` insertion
    are in the same `Ecto.Multi` — only one job can insert `AggregateWorker`.
  - `AggregateWorker` runs exactly once regardless of which page finished last.

  ### Failure behavior

  If any `OcrWorker` exhausts its retries:
  - `jobs_completed` never reaches `jobs_total`
  - `AggregateWorker` is never inserted
  - The record stays in partial state

  To detect stalled runs, add a scheduled `Cron` worker that queries for records
  where `jobs_completed < jobs_total AND updated_at < now() - interval '1 hour'`
  and marks them as failed.
  """

  @doc """
  Normalizes `Repo.transaction/1` output to `:ok` or `{:error, reason}`.

  `Repo.transaction/1` on an `Ecto.Multi` returns:
  - `{:ok, %{step_name => result, ...}}` when all steps succeed
  - `{:error, failed_step, reason, changes_so_far}` when a step fails

  Oban's `perform/1` expects `:ok` or `{:error, reason}`.
  Call this at the end of every `Ecto.Multi |> Repo.transaction()` chain.

  ## Example

      Ecto.Multi.new()
      |> Ecto.Multi.run(:save, fn _, _ -> save(id, result) end)
      |> Oban.insert(:next, NextWorker.new(%{"record_id" => id}))
      |> Runtime.repo!().transaction()
      |> Worker.normalize_transaction()
  """
  @spec normalize_transaction({:ok, map()} | {:error, atom(), term(), map()}) ::
          :ok | {:error, term()}
  def normalize_transaction({:ok, _}), do: :ok
  def normalize_transaction({:error, _step, reason, _changes}), do: {:error, reason}
end
