defmodule Contexla.Applications.Sdk.Worker do
  @moduledoc """
  Patterns and helpers for Oban workers in Contexla applications.

  ## Usage

  Application workers should use this module instead of `Oban.Worker` directly:

      use Contexla.Applications.Sdk.Worker, queue: :my_queue, max_attempts: 3

  Within `Ecto.Multi` chains, replace direct `Oban.insert` calls with
  `Background.Queue.in_multi/3` and `Background.Queue.enqueue_all_in_multi/3`.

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
        use Contexla.Applications.Sdk.Worker, queue: :pdf, max_attempts: 3

        alias Contexla.Applications.Sdk.{Runtime, Worker}

        def perform(%Job{args: %{"record_id" => id}}) do
          with {:ok, image_paths} <- extract_images(id) do
            Ecto.Multi.new()
            |> Ecto.Multi.run(:save, fn _, _ -> save_image_paths(id, image_paths) end)
            |> Background.Queue.in_multi(:next, OcrWorker.new(%{"record_id" => id}))
            |> Runtime.repo!().transaction()
            |> Worker.normalize_transaction()
          end
        end
      end

      defmodule MyApp.Workers.OcrWorker do
        use Contexla.Applications.Sdk.Worker, queue: :ocr, max_attempts: 10

        alias Contexla.Applications.Sdk.{Runtime, Worker}

        def perform(%Job{args: %{"record_id" => id}}) do
          image_paths = load_image_paths(id)   # reads what ExtractWorker saved

          with {:ok, colors} <- run_ocr(image_paths) do
            Ecto.Multi.new()
            |> Ecto.Multi.run(:save, fn _, _ -> save_colors(id, colors) end)
            |> Background.Queue.in_multi(:next, ValidateWorker.new(%{"record_id" => id}))
            |> Runtime.repo!().transaction()
            |> Worker.normalize_transaction()
          end
        end
      end

      defmodule MyApp.Workers.ValidateWorker do
        use Contexla.Applications.Sdk.Worker, queue: :default, max_attempts: 3

        def perform(%Job{args: %{"record_id" => id}}) do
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
  - The final job has no `Background.Queue.in_multi` — it just saves the result and returns `:ok`.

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
        use Contexla.Applications.Sdk.Worker, queue: :default, max_attempts: 3

        alias Contexla.Applications.Sdk.{Runtime, Worker}
        alias Contexla.Platform.Background

        def perform(%Job{args: %{"record_id" => id}}) do
          with {:ok, pages} <- extract_pages(id) do
            jobs = Enum.map(pages, fn page ->
              OcrWorker.new(%{"record_id" => id, "page" => page})
            end)

            Ecto.Multi.new()
            |> Ecto.Multi.run(:counter, fn _, _ -> set_jobs_total(id, length(pages)) end)
            |> Background.Queue.enqueue_all_in_multi(:jobs, jobs)
            |> Runtime.repo!().transaction()
            |> Worker.normalize_transaction()
          end
        end
      end

      defmodule MyApp.Workers.OcrWorker do
        use Contexla.Applications.Sdk.Worker, queue: :ocr, max_attempts: 10

        alias Contexla.Applications.Sdk.{Runtime, Worker}
        alias Contexla.Platform.Background

        def perform(%Job{args: %{"record_id" => id, "page" => page}}) do
          with {:ok, colors} <- run_ocr(id, page) do
            Ecto.Multi.new()
            |> Ecto.Multi.run(:save,  fn _, _             -> save_page_colors(id, page, colors) end)
            |> Ecto.Multi.run(:count, fn _, _             -> increment_completed(id) end)
            |> Ecto.Multi.run(:next,  fn _, %{count: row} ->
                 if row.jobs_completed == row.jobs_total do
                   Background.Queue.enqueue(AggregateWorker.new(%{"record_id" => id}))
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
        use Contexla.Applications.Sdk.Worker, queue: :default, max_attempts: 3

        def perform(%Job{args: %{"record_id" => id}}) do
          all_colors = load_all_page_colors(id)

          with {:ok, report} <- validate_accessibility(all_colors) do
            save_report(id, report)
          end
        end
      end

  ### How fan-out works

  - `SplitWorker` inserts all `OcrWorker` jobs at once via `Background.Queue.enqueue_all_in_multi/3`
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

  ---

  ## Pattern 3: Step progress tracking

  Surfaces the status of each worker step to the UI in real time. The user sees
  each step transition from `:pending` → `:running` → `:done` (or `:failed`) as
  workers execute.

  This is not a separate execution pattern — it is a visibility layer you add
  on top of Pattern 1 (linear chain) or Pattern 2 (fan-out). The workers
  already chain themselves; you add status writes so the UI can reflect progress.

  ### When to use

  - The operation takes more than a few seconds and the user is waiting
  - Steps are meaningfully distinct to the user (extract, analyse, validate)
  - You want to show which step failed without exposing internal error details

  Real-world examples:
  - PDF → OCR → accessibility validation (show each stage as it runs)
  - Import → validate → enrich → index (progress bar per step)
  - Crawl → extract → classify → report (long-running pipeline visible to user)

  ### Database schema

  Add a `steps` JSONB column to the table that tracks your run. Each key is a
  step name, each value is its status string:

      # In your migration:
      add :steps, :map, default: %{}

      # At runtime the column holds:
      %{
        "extract"  => "running",
        "ocr"      => "pending",
        "validate" => "pending"
      }

  Initialise it when the run record is created, before any worker starts:

      %Run{}
      |> Run.changeset(%{
        status: :queued,
        steps: %{"extract" => "pending", "ocr" => "pending", "validate" => "pending"}
      })
      |> Repo.insert!()

  ### Worker pattern

  Each worker marks itself `:running` immediately on entry, then updates to
  `:done` atomically inside the same `Ecto.Multi` that saves its result and
  inserts the next job. This keeps step status and chain insertion consistent:
  if the transaction rolls back, the step stays `:running` and Oban retries.

      defmodule MyApp.Workers.ExtractWorker do
        use Contexla.Applications.Sdk.Worker, queue: :pdf, max_attempts: 3

        alias Contexla.Applications.Sdk.{Runtime, Worker}
        alias Contexla.Platform.Background
        alias MyApp.{OcrWorker, Run}

        def perform(%Job{args: %{"run_id" => run_id}}) do
          set_step(run_id, "extract", :running)

          with {:ok, images} <- extract_images(run_id) do
            Ecto.Multi.new()
            |> Ecto.Multi.run(:save,  fn _, _ -> save_images(run_id, images) end)
            |> Ecto.Multi.run(:step,  fn _, _ -> set_step(run_id, "extract", :done) end)
            |> Background.Queue.in_multi(:next, OcrWorker.new(%{"run_id" => run_id}))
            |> Runtime.repo!().transaction()
            |> Worker.normalize_transaction()
          else
            {:error, reason} ->
              set_step(run_id, "extract", :failed)
              {:error, reason}
          end
        end

        defp set_step(run_id, step, status) do
          run = Runtime.repo!().get!(Run, run_id)
          updated_steps = Map.put(run.steps, step, to_string(status))

          run
          |> Run.changeset(%{steps: updated_steps})
          |> Runtime.repo!().update()
        end
      end

  Repeat the same pattern for `OcrWorker` (step `"ocr"`) and `ValidateWorker`
  (step `"validate"`). The final worker has no `Background.Queue.in_multi` but still updates
  its step and the overall run status atomically:

      def perform(%Job{args: %{"run_id" => run_id}}) do
        set_step(run_id, "validate", :running)

        with {:ok, report} <- validate(run_id) do
          Ecto.Multi.new()
          |> Ecto.Multi.run(:save,   fn _, _ -> save_report(run_id, report) end)
          |> Ecto.Multi.run(:step,   fn _, _ -> set_step(run_id, "validate", :done) end)
          |> Ecto.Multi.run(:finish, fn _, _ -> set_run_status(run_id, :succeeded) end)
          |> Runtime.repo!().transaction()
          |> Worker.normalize_transaction()
        else
          {:error, reason} ->
            set_step(run_id, "validate", :failed)
            set_run_status(run_id, :failed)
            {:error, reason}
        end
      end

  ### UI integration

  The LiveView polls while the run is active and reads step statuses directly
  from the run record — no separate query needed.

      # In your LiveView mount/3:
      if connected?(socket) && run_active?(socket.assigns.run) do
        Process.send_after(self(), :poll, 1_000)
      end

      # Poll handler — reschedules while run is active:
      def handle_info(:poll, socket) do
        run = load_run(socket.assigns.run.id)
        if run_active?(run), do: Process.send_after(self(), :poll, 1_000)
        {:noreply, assign(socket, :run, run)}
      end

      defp run_active?(run), do: run.status in [:queued, :running]

  Render step statuses from `run.steps` in the template:

      <%!-- In your .heex template --%>
      <div class="space-y-2">
        <.step_row label="Extract images" status={@run.steps["extract"]} />
        <.step_row label="OCR"            status={@run.steps["ocr"]} />
        <.step_row label="Accessibility"  status={@run.steps["validate"]} />
      </div>

  A minimal `step_row` component:

      attr :label,  :string, required: true
      attr :status, :string, default: "pending"

      defp step_row(assigns) do
        ~H\"""
        <div class="flex items-center gap-3 text-sm">
          <.step_icon status={@status} />
          <span class={if @status == "running", do: "font-medium", else: "text-text-muted"}>
            {@label}
          </span>
          <span class="ml-auto text-xs text-text-muted capitalize">{@status}</span>
        </div>
        \"""
      end

      defp step_icon(%{status: "done"}    = a), do: ~H|<.icon name="hero-check-circle"      class="size-4 text-success" />|
      defp step_icon(%{status: "running"} = a), do: ~H|<.icon name="hero-arrow-path"        class="size-4 animate-spin text-primary" />|
      defp step_icon(%{status: "failed"}  = a), do: ~H|<.icon name="hero-x-circle"          class="size-4 text-danger" />|
      defp step_icon(a),                         do: ~H|<.icon name="hero-ellipsis-horizontal" class="size-4 text-text-muted" />|

  ### What the user sees

      ✓  Extract images   done
      ⟳  OCR              running        ← spinning, updates live
      …  Accessibility    pending
      …  Save report      pending

  ### Failure behavior

  If OCR fails all retries:
  - `"ocr"` step shows `"failed"` in the UI immediately
  - `"validate"` and `"save"` stay `"pending"` — they were never started
  - The run status is set to `:failed`
  - The user knows exactly which step broke without seeing internal errors

  On Oban retry, the step flips back to `"running"` at the start of `perform/1`,
  giving the user live feedback that the step is being retried.
  """

  defmacro __using__(opts) do
    quote do
      use Oban.Worker, unquote(opts)
      alias Oban.Job
      alias Contexla.Platform.Background.Queue
      @compile {:no_warn_undefined, [Contexla.Platform.Background.Queue]}
    end
  end

  @doc """
  Normalizes `Repo.transaction/1` output to `:ok` or `{:error, reason}`.

  `Repo.transaction/1` on an `Ecto.Multi` returns:
  - `{:ok, %{step_name => result, ...}}` when all steps succeed
  - `{:error, failed_step, reason, changes_so_far}` when a step fails

  Oban's `perform/1` expects `:ok` or `{:error, reason}`.
  Call this at the end of every `Ecto.Multi |> Repo.transaction()` chain.

  ## Example

      alias Contexla.Platform.Background

      Ecto.Multi.new()
      |> Ecto.Multi.run(:save, fn _, _ -> save(id, result) end)
      |> Background.Queue.in_multi(:next, NextWorker.new(%{"record_id" => id}))
      |> Runtime.repo!().transaction()
      |> Worker.normalize_transaction()
  """
  @spec normalize_transaction({:ok, map()} | {:error, atom(), term(), map()}) ::
          :ok | {:error, term()}
  def normalize_transaction({:ok, _}), do: :ok
  def normalize_transaction({:error, _step, reason, _changes}), do: {:error, reason}
end
