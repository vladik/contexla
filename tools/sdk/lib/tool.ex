defmodule Contexla.Tools.Sdk.Tool do
  @moduledoc """
  Behaviour for Contexla platform tool OTP applications.

  Tools are platform services that expose a named, versioned capability
  to applications via `Runtime.request_tool/6`. Unlike user-facing Applications,
  tools are installed and operated by the platform — not by customers.

  ## What a tool is

  A tool wraps one external capability:

  - **Headless browser** — renders a URL with full JS execution, returns HTML or screenshot
  - **PDF extractor** — opens a PDF via pdfium, extracts text and images
  - **OCR** — submits an image to Tesseract, AWS Textract, or Google Vision, returns text
  - **External API** — calls a third-party service with platform-managed credentials

  Each tool is an independent OTP application, deployed and scaled separately.

  ## Structure

      tools/
        my_tool/
          tool.json                   ← manifest: id, version, queue, schemas
          mix.exs
          lib/
            package.ex                ← implements Sdk.Tool (@callback execute/2)
            workers/tool_worker.ex    ← background worker, calls execute/2, reports result
            client.ex                 ← external service client, protocol details
          test/

  ## Invocation flow

      App worker calls Runtime.request_tool/6
        └─ Platform creates invocation record (status: :pending)
        └─ Platform inserts ToolWorker job into the tool's Oban queue

      ToolWorker.perform/1 runs (bounded by queue concurrency = pool size)
        └─ Calls Package.execute/2
        └─ Calls Runtime.complete_tool_invocation/2 with {:ok, output} or {:error, reason}
        └─ Platform writes result to invocation record (status: :succeeded / :failed)

      App worker calls Runtime.get_tool_invocation/3 to poll
        └─ Sees :succeeded, reads output map, continues processing
        └─ Sees :pending/:running, reschedules itself to poll again later

  ## App-side orchestration pattern

  Application workers invoke tools asynchronously. The invocation ID is stored
  on the run record so the job can resume after Oban reschedules it.

      # In an application worker:

      # First execution — no invocation yet, request the tool
      def perform(%Job{args: %{"run_id" => run_id} = args})
          when not is_map_key(args, "invocation_id") do
        {:ok, inv} =
          Runtime.request_tool(
            actor_id, instance_id,
            "com.contexla.tool.pdf-text", "0.1.0",
            %{"url" => load_pdf_url(run_id)}
          )

        store_invocation_id(run_id, inv.id)

        # Re-enqueue self with the invocation ID; poll in 5 s
        Runtime.enqueue(__MODULE__,
          %{"run_id" => run_id, "invocation_id" => inv.id},
          schedule_in: 5)
        :ok
      end

      # Subsequent executions — poll for the result
      def perform(%Job{args: %{"run_id" => run_id, "invocation_id" => inv_id}}) do
        {:ok, inv} = Runtime.get_tool_invocation(actor_id, instance_id, inv_id)

        case inv.status do
          :succeeded ->
            process_result(run_id, inv.output)

          :failed ->
            {:error, :tool_failed}

          _pending_or_running ->
            Runtime.enqueue(__MODULE__,
              %{"run_id" => run_id, "invocation_id" => inv_id},
              schedule_in: 5)
            :ok
        end
      end

  `store_invocation_id/2` persists the ID so the first job is idempotent on
  retry — if the platform call succeeded but the job crashed before rescheduling,
  the next retry sees the stored ID and skips the `request_tool` call.

  ## Communication strategy in Client

  The `Client` module handles the actual communication with the external
  service. Pick the strategy that matches the tool's external dependency:

  - `System.cmd` — one-shot CLI tools (pdftotext, Tesseract, ffmpeg).
    The worker blocks until the process exits. No pool needed.

  - Erlang Port via `Exile` — long-running processes (headless browsers,
    persistent daemons). Start N ports in `Application`, manage them in a
    pool supervisor, check in/out per job.

  - `Req` — remote HTTP APIs (AWS Textract, Google Vision, cloud services).
    Pure HTTP; the capability runs elsewhere.

  ## Pool management via Oban queue concurrency

  Oban's queue concurrency is the pool. No external pool process needed.

      # Platform Oban config — limits headless browser pool to 3 instances
      queues: [headless_browser: 3]

  When all 3 slots are occupied, new jobs wait in the Postgres queue.
  Oban dispatches the next job as soon as a slot frees. BEAM supervises
  each running job in isolation — a crash in one browser instance does not
  affect the others.

  For tools that hold external resources (browser processes, GPU slots,
  licensed library instances), size `concurrency` to match what the host
  machine can sustain.

  ## Running on a dedicated machine

  Because each tool is an independent OTP application and Oban uses Postgres
  as its job broker, tools can run on separate hardware without changing any
  application code:

  1. Deploy the tool OTP app to a machine sized for its workload
     (e.g. a node with Chromium installed for a headless browser tool)
  2. Connect it to the same Postgres database as the platform
  3. Configure the same Oban queue name as declared in `tool.json`
  4. The platform inserts jobs; the tool machine picks them up and runs them
  5. Apps poll for results via the platform Runtime — the tool's location
     is fully transparent to application code

  This is the BEAM/Oban distributed execution model: the job queue in
  Postgres is the coordination point, not a shared process or RPC call.

  ## Callbacks

  - `tool_id/0`      — stable identifier, must match `toolId` in `tool.json`
  - `tool_version/0` — semver string, must match `version` in `tool.json`
  - `execute/2`      — receives validated input, returns `{:ok, output}` or `{:error, reason}`

  `execute/2` runs inside a background worker process. It may block on I/O,
  call external processes, or take minutes to complete. If it raises or
  returns `{:error, _}`, the job is retried according to `maxAttempts` in `tool.json`.
  """

  @doc "Stable tool identifier. Must match `toolId` in tool.json."
  @callback tool_id() :: String.t()

  @doc "Semantic version string. Must match `version` in tool.json."
  @callback tool_version() :: String.t()

  @doc """
  Executes the tool with the given input and options.

  Called by `ToolWorker` inside a background job. May perform long-running
  external I/O, acquire and release resources, or call external processes.

  Must return `{:ok, output}` where `output` is a plain map matching the
  `outputSchema` declared in `tool.json`, or `{:error, reason}` to signal
  failure. On `{:error, reason}`, the job is retried up to `maxAttempts`.

  Always release acquired resources (browser instance, file handles, process
  ports) before returning — including on the error path.
  """
  @callback execute(input :: map(), opts :: keyword()) ::
              {:ok, output :: map()}
              | {:ok, output :: map(), files :: [map()]}
              | {:error, term()}

  @doc """
  Optional functional health check. Called by the platform after system
  requirement checks pass. Return :ok if the tool is operational,
  {:error, reason} if not. Implement only when a runtime probe adds
  meaningful value beyond the system requirement shell checks.
  """
  @callback health_check() :: :ok | {:error, term()}

  @optional_callbacks health_check: 0
end
