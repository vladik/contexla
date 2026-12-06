defmodule Contexla.Applications.Sdk.Runtime do
  @moduledoc """
  Typed access to the bounded runtime services supplied by the Contexla host.

  Applications use these functions instead of depending on platform modules or
  dynamically naming platform functions. The host remains responsible for
  actor scoping, authorization, validation, audit, and execution policy.
  """

  alias Contexla.Applications.Sdk.Instance

  @otp_app :contexla_application_sdk

  @spec repo!() :: module()
  def repo!, do: service!(:repo)

  @spec create_instance(binary(), map()) :: {:ok, Instance.t()} | {:error, term()}
  def create_instance(actor_id, attrs),
    do: platform().create_instance(actor_id, attrs)

  @spec get_instance(binary(), binary()) :: {:ok, Instance.t()} | {:error, term()}
  def get_instance(actor_id, instance_id),
    do: platform().get_instance(actor_id, instance_id)

  @spec update_instance_config(binary(), binary(), map()) ::
          {:ok, Instance.t()} | {:error, term()}
  def update_instance_config(actor_id, instance_id, config),
    do: platform().update_instance_config(actor_id, instance_id, config)

  @spec get_artifact(binary(), binary()) :: {:ok, struct()} | {:error, term()}
  def get_artifact(actor_id, artifact_id),
    do: platform().get_artifact(actor_id, artifact_id)

  @spec list_artifacts(binary(), binary()) :: [struct()]
  def list_artifacts(actor_id, instance_id),
    do: platform().list_artifacts(actor_id, instance_id)

  @spec artifact_path(struct()) :: Path.t()
  def artifact_path(artifact), do: platform().artifact_path(artifact)

  @spec invoke_operation(binary(), binary(), binary(), map(), keyword()) :: term()
  def invoke_operation(actor_id, instance_id, operation_id, input, options \\ []),
    do: platform().invoke_operation(actor_id, instance_id, operation_id, input, options)

  @doc """
  Enqueues an Oban worker job through the platform.

  ## Options

  - `schedule_in: seconds` — delay execution by the given number of seconds
  - Any keyword accepted by `Oban.Job.new/2`
  """
  @spec enqueue(module(), map(), keyword()) :: {:ok, struct()} | {:error, term()}
  def enqueue(worker, args, options \\ []), do: platform().enqueue(worker, args, options)

  @doc """
  Requests an asynchronous platform tool invocation.

  `tool_id` and `tool_version` identify the platform tool contract.
  `input` is passed directly to the tool. `opts` may include
  `parent_run_id:` to associate the invocation with a durable run.

  Returns `{:ok, invocation}` where `invocation.id` should be persisted
  immediately so the job is idempotent on retry, then passed to
  `get_tool_invocation/3` to poll for the result.

  ## Orchestration pattern

  Tools are asynchronous. The calling worker re-enqueues itself with the
  invocation ID in args, then polls on each subsequent execution.

      # First execution — request the tool, persist the ID, reschedule
      def perform(%Oban.Job{args: %{"run_id" => run_id} = args})
          when not is_map_key(args, "invocation_id") do
        {:ok, inv} =
          Runtime.request_tool(
            actor_id, instance_id,
            "com.contexla.tool.pdf-text", "0.1.0",
            %{"url" => load_pdf_url(run_id)}
          )

        store_invocation_id(run_id, inv.id)

        Runtime.enqueue(__MODULE__,
          %{"run_id" => run_id, "invocation_id" => inv.id},
          schedule_in: 5)
        :ok
      end

      # Subsequent executions — poll, retry, or continue
      def perform(%Oban.Job{args: %{"run_id" => run_id, "invocation_id" => inv_id}}) do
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

  Persisting the invocation ID before rescheduling makes the first job
  idempotent — if `request_tool` succeeded but the job crashed before
  rescheduling, the retry sees the stored ID and skips the request.
  """
  @spec request_tool(binary(), binary(), binary(), binary(), map(), keyword()) ::
          {:ok, struct()} | {:error, term()}
  def request_tool(actor_id, instance_id, tool_id, tool_version, input, opts \\ []),
    do: platform().request_tool(actor_id, instance_id, tool_id, tool_version, input, opts)

  @doc """
  Fetches the current status and output of a tool invocation.

  Returns `{:ok, invocation}` where `invocation.status` is one of:
  `:pending | :running | :succeeded | :failed | :timed_out | :cancelled`

  On `:succeeded`, `invocation.output` holds the tool result map.
  See `request_tool/6` for the full orchestration pattern.
  """
  @spec get_tool_invocation(binary(), binary(), binary()) ::
          {:ok, struct()} | {:error, term()}
  def get_tool_invocation(actor_id, instance_id, invocation_id),
    do: platform().get_tool_invocation(actor_id, instance_id, invocation_id)

  @doc """
  Imports an uploaded file as a typed source artifact on the platform.

  `contract` identifies the adapter contract the source conforms to
  (e.g. `"drupal.assessment.snapshot.v1"`). `path` is the local path of the
  uploaded file. Options may include `filename:` for the display filename.

  Returns `{:ok, artifact}` on success. The artifact's `metadata` map includes
  `"adapter_contract"` so callers can retrieve the contract later.
  """
  @spec import_source(binary(), binary(), String.t(), Path.t(), keyword()) ::
          {:ok, struct()} | {:error, term()}
  def import_source(actor_id, instance_id, contract, path, opts \\ []),
    do: platform().import_source(actor_id, instance_id, contract, path, opts)

  @doc """
  Looks up an installed adapter by its ID.

  Returns `{:ok, {integration, adapter}}` when the adapter is available, or
  `{:error, :not_found}` if no integration providing that adapter is installed.
  """
  @spec fetch_adapter(String.t()) :: {:ok, {struct(), struct()}} | {:error, :not_found}
  def fetch_adapter(adapter_id), do: platform().fetch_adapter(adapter_id)

  @spec gateway_read(binary() | nil, String.t(), String.t() | nil) ::
          {:ok, map()} | {:error, term()}
  def gateway_read(connection_id, path_template, entity_ref \\ nil)
  def gateway_read(nil, _path_template, _entity_ref), do: {:error, :no_connection}
  def gateway_read(connection_id, path_template, entity_ref),
    do: platform().gateway_read(connection_id, path_template, entity_ref)

  @doc """
  Fetches all pages from a paginated connection endpoint.

  Returns `{:ok, %{items: list(), pages: n, fetched_at: dt, truncated: bool}}`.
  `truncated: true` means the `max_pages` limit was reached before the last page.

  ## Options

  - `max_pages:` — maximum number of pages to fetch (default 10)
  """
  @spec gateway_read_all(binary() | nil, String.t(), keyword()) ::
          {:ok,
           %{
             items: list(),
             pages: non_neg_integer(),
             fetched_at: DateTime.t(),
             truncated: boolean()
           }}
          | {:error, term()}
  def gateway_read_all(connection_id, path_template, opts \\ [])
  def gateway_read_all(nil, _path_template, _opts), do: {:error, :no_connection}
  def gateway_read_all(connection_id, path_template, opts),
    do: platform().gateway_read_all(connection_id, path_template, opts)

  @doc """
  Returns the current health status for a connection.

  - `{:healthy, nil}` — circuit closed, no active session backoff
  - `{:degraded, map()}` — recent read failures but below circuit-open threshold
  - `{:unavailable, atom()}` — circuit open or session in exponential backoff

  Applications can call this before scheduling work to avoid queuing jobs
  for unreachable systems.
  """
  @spec connection_health(binary()) ::
          {:healthy, nil} | {:degraded, map()} | {:unavailable, atom()}
  def connection_health(connection_id), do: platform().connection_health(connection_id)

  @spec list_connections() :: [map()]
  def list_connections(), do: platform().list_connections()

  defp platform, do: service!(:platform)

  defp service!(name) when is_atom(name) do
    @otp_app
    |> Application.fetch_env!(:services)
    |> Map.fetch!(name)
  end
end
