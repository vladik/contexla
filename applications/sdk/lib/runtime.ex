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

  @spec invoke_operation(binary(), binary(), binary(), map(), keyword()) :: term()
  def invoke_operation(actor_id, instance_id, operation_id, input, options \\ []),
    do: platform().invoke_operation(actor_id, instance_id, operation_id, input, options)

  @doc """
  Enqueues an Oban worker job through the platform.

  ## Options

  - `schedule_in: seconds` — delay execution by the given number of seconds
  - Any keyword accepted by the job builder
  """
  @spec enqueue(module(), map(), keyword()) :: {:ok, struct()} | {:error, term()}
  def enqueue(worker, args, options \\ []), do: platform().enqueue(worker, args, options)

  @doc "Starts a tracked workflow run. Returns `{:ok, run}` where `run.id` is passed to the other workflow functions."
  @spec workflow_start(String.t(), keyword()) :: {:ok, struct()} | {:error, term()}
  def workflow_start(type, opts \\ []), do: platform().workflow_start(type, opts)

  @doc "Fans out a list of Oban job changesets atomically within a workflow run."
  @spec workflow_fan_out(binary(), [struct()]) :: {:ok, struct()} | {:error, term()}
  def workflow_fan_out(run_id, jobs), do: platform().workflow_fan_out(run_id, jobs)

  @doc "Marks one step as done. Returns `{:ok, run, :done}` for the caller completing the last step; others get `{:ok, run, :in_progress}`."
  @spec workflow_step_done(binary()) :: {:ok, struct(), :done | :in_progress} | {:error, term()}
  def workflow_step_done(run_id), do: platform().workflow_step_done(run_id)

  @doc "Marks the workflow run as failed. Idempotent."
  @spec workflow_step_failed(binary(), term()) :: {:ok, struct()} | {:error, term()}
  def workflow_step_failed(run_id, reason), do: platform().workflow_step_failed(run_id, reason)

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
      def perform(%Job{args: %{"run_id" => run_id} = args})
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
  Retrieves artifact metadata for an artifact owned by the given instance.
  Returns `{:ok, map()}` where the map has keys: id, filename, content_type,
  size_bytes, sha256, resource_type, resource_id, application_instance_id, inserted_at.
  """
  @spec get_artifact(binary(), binary(), binary()) :: {:ok, map()} | {:error, term()}
  def get_artifact(actor_id, instance_id, artifact_id) do
    svc = platform()

    if function_exported?(svc, :get_artifact, 3),
      do: svc.get_artifact(actor_id, instance_id, artifact_id),
      else: {:error, :not_supported}
  end

  @doc """
  Lists artifacts for a resource owned by the given instance.
  `resource_type` and `resource_id` identify the owning resource
  (e.g. `"tool_invocation"` and `invocation.id`).
  """
  @spec list_artifacts(binary(), binary(), String.t(), String.t()) ::
          {:ok, [map()]} | {:error, term()}
  def list_artifacts(actor_id, instance_id, resource_type, resource_id) do
    svc = platform()

    if function_exported?(svc, :list_artifacts, 4),
      do: svc.list_artifacts(actor_id, instance_id, resource_type, resource_id),
      else: {:ok, []}
  end

  @doc """
  Downloads artifact bytes. Returns `{:ok, bytes, metadata}` where `metadata` is
  the same map as returned by `get_artifact/3`.
  """
  @spec download_artifact(binary(), binary(), binary()) ::
          {:ok, binary(), map()} | {:error, term()}
  def download_artifact(actor_id, instance_id, artifact_id) do
    svc = platform()

    if function_exported?(svc, :download_artifact, 3),
      do: svc.download_artifact(actor_id, instance_id, artifact_id),
      else: {:error, :not_supported}
  end

  @doc """
  Stores an artifact on behalf of an application instance.
  `resource_type` must be prefixed with the application's manifest ID.
  `attrs` must include `:filename`, `:content_type`, and `:bytes`.
  """
  @spec store_artifact(binary(), binary(), String.t(), String.t(), map()) ::
          {:ok, map()} | {:error, term()}
  def store_artifact(actor_id, instance_id, resource_type, resource_id, attrs) do
    svc = platform()

    if function_exported?(svc, :store_artifact, 5),
      do: svc.store_artifact(actor_id, instance_id, resource_type, resource_id, attrs),
      else: {:error, :not_supported}
  end

  @spec connection_read(
          binary() | nil,
          String.t(),
          String.t() | nil,
          binary() | nil,
          binary() | nil
        ) ::
          {:ok, map()} | {:error, term()}
  def connection_read(
        connection_id,
        path_template,
        entity_ref \\ nil,
        actor_id \\ nil,
        instance_id \\ nil
      )

  def connection_read(nil, _path_template, _entity_ref, _actor_id, _instance_id),
    do: {:error, :no_connection}

  def connection_read(connection_id, path_template, entity_ref, actor_id, instance_id),
    do:
      platform().connection_read(connection_id, path_template, entity_ref, actor_id, instance_id)

  @doc """
  Fetches all pages from a paginated connection endpoint.

  Returns `{:ok, %{items: list(), pages: n, fetched_at: dt, truncated: bool}}`.
  `truncated: true` means the `max_pages` limit was reached before the last page.

  ## Options

  - `max_pages:` — maximum number of pages to fetch (default 10)
  """
  @spec connection_read_all(
          binary() | nil,
          String.t(),
          keyword(),
          binary() | nil,
          binary() | nil
        ) ::
          {:ok,
           %{
             items: list(),
             pages: non_neg_integer(),
             fetched_at: DateTime.t(),
             truncated: boolean()
           }}
          | {:error, term()}
  def connection_read_all(
        connection_id,
        path_template,
        opts \\ [],
        actor_id \\ nil,
        instance_id \\ nil
      )

  def connection_read_all(nil, _path_template, _opts, _actor_id, _instance_id),
    do: {:error, :no_connection}

  def connection_read_all(connection_id, path_template, opts, actor_id, instance_id),
    do: platform().connection_read_all(connection_id, path_template, opts, actor_id, instance_id)

  @doc """
  Returns the current health status for a connection.

  - `{:healthy, map()}` — circuit closed, no active session backoff
  - `{:degraded, map()}` — recent read failures but below circuit-open threshold
  - `{:unavailable, atom()}` — circuit open or session in exponential backoff

  Applications can call this before scheduling work to avoid queuing jobs
  for unreachable systems.
  """
  @spec connection_health(binary()) ::
          {:healthy, map()} | {:degraded, map()} | {:unavailable, atom()}
  def connection_health(connection_id), do: platform().connection_health(connection_id)

  @spec list_connections() :: [map()]
  def list_connections(), do: platform().list_connections()

  @typedoc """
  Params for `connection_write/3`.

  - `method` — HTTP verb to use (required)
  - `payload` — body sent to the connection endpoint (optional)
  """
  @type connection_write_params :: %{
          required(:method) => :post | :put | :patch | :delete,
          optional(:payload) => map() | binary()
        }

  @doc """
  Writes data to a connection endpoint using the connection's configured connector.

  `params` is a `t:connection_write_params/0` map — `method:` is required,
  `payload:` is optional.

  Returns `{:ok, result}` on success where `result` includes `:connector_key`.
  """
  @spec connection_write(
          binary() | nil,
          String.t(),
          connection_write_params(),
          binary() | nil,
          binary() | nil
        ) ::
          {:ok, map()} | {:error, term()}
  def connection_write(connection_id, path_template, params, actor_id \\ nil, instance_id \\ nil)

  def connection_write(nil, _path_template, _params, _actor_id, _instance_id),
    do: {:error, :no_connection}

  def connection_write(connection_id, path_template, params, actor_id, instance_id),
    do: platform().connection_write(connection_id, path_template, params, actor_id, instance_id)

  @doc "Creates a scheduled operation for the given instance. Optionally scoped to a `resource_id`."
  @spec create_schedule(binary(), binary(), map()) :: {:ok, struct()} | {:error, term()}
  def create_schedule(actor_id, instance_id, attrs),
    do: platform().create_schedule(actor_id, instance_id, attrs)

  @doc "Lists scheduled operations for an instance, optionally filtered by `resource_id`."
  @spec list_schedules(binary(), String.t() | nil) :: [struct()]
  def list_schedules(instance_id, resource_id \\ nil),
    do: platform().list_schedules(instance_id, resource_id)

  @doc "Updates a scheduled operation."
  @spec update_schedule(binary(), binary(), binary(), map()) :: {:ok, struct()} | {:error, term()}
  def update_schedule(actor_id, instance_id, schedule_id, attrs),
    do: platform().update_schedule(actor_id, instance_id, schedule_id, attrs)

  @doc "Deletes a scheduled operation."
  @spec delete_schedule(binary(), binary(), binary()) :: {:ok, struct()} | {:error, term()}
  def delete_schedule(actor_id, instance_id, schedule_id),
    do: platform().delete_schedule(actor_id, instance_id, schedule_id)

  @doc """
  Creates a maintenance window for the given resource within an instance.

  `resource_id` is the entity ID (e.g. feed ID, monitor ID) the window applies to.
  `attrs` must include `rrule` (RFC 5545) and `duration_seconds`.
  """
  @spec create_maintenance_window(binary(), binary(), String.t(), map()) ::
          {:ok, struct()} | {:error, term()}
  def create_maintenance_window(actor_id, instance_id, resource_id, attrs),
    do: platform().create_maintenance_window(actor_id, instance_id, resource_id, attrs)

  @doc "Lists maintenance windows for a resource within an instance."
  @spec list_maintenance_windows(binary(), String.t()) :: [struct()]
  def list_maintenance_windows(instance_id, resource_id),
    do: platform().list_maintenance_windows(instance_id, resource_id)

  @doc "Deletes a maintenance window."
  @spec delete_maintenance_window(binary(), binary(), binary()) ::
          {:ok, struct()} | {:error, term()}
  def delete_maintenance_window(actor_id, instance_id, window_id),
    do: platform().delete_maintenance_window(actor_id, instance_id, window_id)

  @doc """
  Returns true if the given resource is currently within an active maintenance window.

  Apps can call this before triggering a manual run to surface a warning to the user.
  Scheduled runs are suppressed automatically — this is for advisory checks only.
  """
  @spec in_maintenance?(binary(), String.t()) :: boolean()
  def in_maintenance?(instance_id, resource_id),
    do: platform().in_maintenance?(instance_id, resource_id)

  @doc """
  Records an audit event on behalf of an actor for an application instance.

  `attrs` must include `:action`, `:resource_type`, and `:resource_id`.
  `:action` must match `^[a-z][a-z0-9_.-]+$` (e.g. `"issue.opened"`).
  `:metadata` is optional and stored as-is.

  Returns `{:ok, entry}` on success. Errors are non-fatal for most callers —
  consider fire-and-forget with `Task.start`.

  ## Example

      Runtime.record_audit_event(actor_id, instance_id, %{
        action: "issue.opened",
        resource_type: "monitor",
        resource_id: monitor.id,
        metadata: %{kind: "value_mismatch"}
      })
  """
  @spec record_audit_event(binary(), binary() | nil, map()) ::
          {:ok, struct()} | {:error, term()}
  def record_audit_event(actor_id, instance_id, attrs),
    do: platform().record_audit_event(actor_id, instance_id, attrs)

  @doc """
  Sends a notification to all verified recipients in the given group.

  Email recipients receive a plain-text email. Webhook URL recipients receive
  an HTTP POST via the outbound webhook queue. Passes through immediately for
  `nil` group IDs (no-op).

  Call from a `Task.start` if you do not need the return value on the critical path.
  """
  @spec notify(binary() | nil, String.t(), String.t(), map()) :: :ok | {:error, term()}
  def notify(group_id, subject, body, metadata \\ %{})
  def notify(nil, _subject, _body, _metadata), do: :ok

  def notify(group_id, subject, body, metadata),
    do: platform().notify(group_id, subject, body, metadata)

  @doc "Returns the safe settings for an authorized resource of this Application Instance."
  def notification_assignment(instance, source),
    do: notification_service(:notification_assignment, [instance, source])

  @doc "Captures the committed routing stamp before an authoritative observation begins."
  def capture_notification_routing(instance, source),
    do: notification_service(:capture_notification_routing, [instance, source])

  @doc "Updates the resource assignment. When supplied, overrides replace the prior sparse map."
  def put_notification_assignment(instance, source, attrs),
    do: notification_service(:put_notification_assignment, [instance, source, attrs])

  @doc "Deactivates an owning resource without deleting its notification history."
  def deactivate_notification_resource(instance, source),
    do: notification_service(:deactivate_notification_resource, [instance, source])

  @doc "Explicitly reactivates an available resource under the current actor."
  def reactivate_notification_resource(instance, source),
    do: notification_service(:reactivate_notification_resource, [instance, source])

  @doc "Retires a resource permanently at the owning deletion boundary."
  def retire_notification_resource(instance, source),
    do: notification_service(:retire_notification_resource, [instance, source])

  @doc "Submits an independent occurrence using producer-owned identity and content."
  def publish_notification_event(instance, source, event) do
    with :ok <- Contexla.Applications.Sdk.Notification.validate_event(event),
         do: notification_service(:publish_notification_event, [instance, source, event])
  end

  @doc "Submits ordered condition state, including invalidation without recovery."
  def report_notification_condition(instance, source, report) do
    with :ok <- Contexla.Applications.Sdk.Notification.validate_condition(report),
         do: notification_service(:report_notification_condition, [instance, source, report])
  end

  defp notification_service(callback, args) do
    service = Application.get_env(@otp_app, :services, %{})[:platform]

    if service && Code.ensure_loaded?(service) &&
         function_exported?(service, callback, length(args)),
       do: apply(service, callback, args),
       else: {:error, :notifications_unsupported}
  end

  @doc """
  Lists recent events recorded for a connection (reads, writes, webhook receipts).

  ## Options

  - `limit:` — maximum number of events to return (default 20)
  """
  @spec list_connection_events(binary(), keyword()) :: [struct()]
  def list_connection_events(connection_id, opts \\ []),
    do: platform().list_connection_events(connection_id, opts)

  @doc """
  Returns aggregated statistics for a connection: total call count, error rate,
  and average duration in milliseconds.

  Returns `%{total: integer, error_rate: float, avg_duration_ms: float | nil}`.
  """
  @spec connection_summary(binary()) :: %{
          total: non_neg_integer(),
          error_rate: float(),
          avg_duration_ms: float() | nil
        }
  def connection_summary(connection_id),
    do: platform().connection_summary(connection_id)

  @doc """
  Returns the schema exposed by the connector backing `connection_id`.

  Returns `{:ok, %{fields: [...], resources: [...]}}` when the connector
  supports schema discovery, or `:not_supported` when it does not.
  Applications use this to populate field-mapping UIs without hardcoding
  connector field names.
  """
  @spec connector_schema(binary()) :: {:ok, map()} | :not_supported | {:error, term()}
  def connector_schema(connection_id),
    do: platform().connector_schema(connection_id)

  @doc """
  Broadcasts a message to all subscribers of `topic` via the platform PubSub server.

  Use this instead of referencing `Phoenix.PubSub` or the platform's PubSub
  server name directly. Topic naming is owned by the calling application —
  use a namespaced prefix to avoid collisions (e.g. `"cim:monitor:\#{id}"`).
  """
  @spec broadcast(String.t(), term()) :: :ok | {:error, term()}
  def broadcast(topic, message), do: platform().broadcast(topic, message)

  @doc """
  Subscribes the calling process to `topic` on the platform PubSub server.

  Call from a LiveView `mount/3` to receive messages sent via `broadcast/2`.
  The subscription is process-scoped and cleaned up automatically when the
  process exits.
  """
  @spec subscribe(String.t()) :: :ok | {:error, term()}
  def subscribe(topic), do: platform().subscribe(topic)

  @doc "Returns the current deployment topology: `:standalone` or `:distributed`."
  @spec topology() :: :standalone | :distributed
  def topology, do: platform().topology()

  @doc """
  Runs a prompt through the platform's Intelligence.Runner without a user context.

  `messages` is a list of `%{"role" => "user" | "assistant", "content" => text}` maps.
  Options:
  - `system:` String.t() — system prompt override (required when no `ctx:` is set)
  - `tools:` :none | :all | [tool_name] — tools to expose (default :none)
  - `model:` String.t() — model override

  Returns `{:ok, text}` or `{:error, :no_provider}` when no AI provider is configured.
  """
  @spec run_intelligence([map()], keyword()) :: {:ok, String.t()} | {:error, term()}
  def run_intelligence(messages, opts \\ []),
    do: platform().run_intelligence(messages, opts)

  @doc "Returns the list of active location tags where `tool_id` is available. Returns `[]` in standalone mode or when the tool is not registered."
  @spec list_available_locations(binary()) :: [String.t()]
  def list_available_locations(tool_id) do
    svc = platform()

    if function_exported?(svc, :list_available_locations, 1),
      do: svc.list_available_locations(tool_id),
      else: []
  end

  defp platform, do: service!(:platform)

  defp service!(name) when is_atom(name) do
    @otp_app
    |> Application.fetch_env!(:services)
    |> Map.fetch!(name)
  end
end
