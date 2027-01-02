defmodule Contexla.Applications.Sdk.PlatformServices do
  @moduledoc """
  Host-side service contract consumed by `Contexla.Applications.Sdk.Runtime`.

  A platform implementation is injected at runtime. Concrete Applications
  compile only against this SDK contract.
  """

  alias Contexla.Applications.Sdk.{Instance, Notification}

  @callback create_instance(binary(), map()) :: {:ok, Instance.t()} | {:error, term()}
  @callback get_instance(binary(), binary()) :: {:ok, Instance.t()} | {:error, term()}
  @callback update_instance_config(binary(), binary(), map()) ::
              {:ok, Instance.t()} | {:error, term()}

  @callback invoke_operation(binary(), binary(), binary(), map(), keyword()) :: term()
  @callback enqueue(module(), map(), keyword()) :: {:ok, struct()} | {:error, term()}

  @callback connection_read(
              connection_id :: binary(),
              path_template :: String.t(),
              entity_ref :: String.t() | nil,
              actor_id :: binary() | nil,
              instance_id :: binary() | nil
            ) ::
              {:ok, map()} | {:error, term()}

  @callback connection_read_all(
              connection_id :: binary(),
              path_template :: String.t(),
              opts :: keyword(),
              actor_id :: binary() | nil,
              instance_id :: binary() | nil
            ) ::
              {:ok,
               %{
                 items: list(),
                 pages: non_neg_integer(),
                 fetched_at: DateTime.t(),
                 truncated: boolean()
               }}
              | {:error, term()}

  @callback connection_health(binary()) ::
              {:healthy, map()} | {:degraded, map()} | {:unavailable, atom()}

  @callback list_connections() :: [map()]

  @callback connection_write(
              connection_id :: binary(),
              path_template :: String.t(),
              params :: map(),
              actor_id :: binary() | nil,
              instance_id :: binary() | nil
            ) ::
              {:ok, map()} | {:error, term()}

  @callback request_tool(binary(), binary(), binary(), binary(), map(), keyword()) ::
              {:ok, struct()} | {:error, term()}

  @callback get_tool_invocation(binary(), binary(), binary()) ::
              {:ok, struct()} | {:error, term()}

  @callback create_schedule(actor_id :: binary(), instance_id :: binary(), attrs :: map()) ::
              {:ok, struct()} | {:error, term()}

  @callback list_schedules(instance_id :: binary(), resource_id :: String.t() | nil) ::
              [struct()]

  @callback update_schedule(
              actor_id :: binary(),
              instance_id :: binary(),
              schedule_id :: binary(),
              attrs :: map()
            ) ::
              {:ok, struct()} | {:error, term()}

  @callback delete_schedule(
              actor_id :: binary(),
              instance_id :: binary(),
              schedule_id :: binary()
            ) ::
              {:ok, struct()} | {:error, term()}

  @callback create_maintenance_window(
              actor_id :: binary(),
              instance_id :: binary(),
              resource_id :: String.t(),
              attrs :: map()
            ) ::
              {:ok, struct()} | {:error, term()}

  @callback list_maintenance_windows(instance_id :: binary(), resource_id :: String.t()) ::
              [struct()]

  @callback delete_maintenance_window(
              actor_id :: binary(),
              instance_id :: binary(),
              window_id :: binary()
            ) ::
              {:ok, struct()} | {:error, term()}

  @callback in_maintenance?(instance_id :: binary(), resource_id :: String.t()) :: boolean()

  # Optional callbacks — added after the initial contract. Implementations that
  # predate these (e.g. test doubles) are not required to define them.
  @optional_callbacks record_audit_event: 3,
                      notify: 4,
                      notification_assignment: 2,
                      put_notification_assignment: 3,
                      deactivate_notification_resource: 2,
                      reactivate_notification_resource: 2,
                      retire_notification_resource: 2,
                      publish_notification_event: 3,
                      report_notification_condition: 3,
                      capture_notification_routing: 2,
                      list_connection_events: 2,
                      connection_summary: 1,
                      connector_schema: 1,
                      broadcast: 2,
                      subscribe: 1,
                      workflow_start: 2,
                      workflow_fan_out: 2,
                      workflow_step_done: 1,
                      workflow_step_failed: 2,
                      topology: 0,
                      run_intelligence: 2,
                      list_available_locations: 1,
                      get_artifact: 3,
                      list_artifacts: 4,
                      download_artifact: 3,
                      store_artifact: 5

  @callback workflow_start(type :: String.t(), opts :: keyword()) ::
              {:ok, struct()} | {:error, term()}

  @callback workflow_fan_out(run_id :: binary(), jobs :: [struct()]) ::
              {:ok, struct()} | {:error, term()}

  @callback workflow_step_done(run_id :: binary()) ::
              {:ok, struct(), :done | :in_progress} | {:error, term()}

  @callback workflow_step_failed(run_id :: binary(), reason :: term()) ::
              {:ok, struct()} | {:error, term()}

  @callback record_audit_event(
              actor_id :: binary(),
              instance_id :: binary() | nil,
              attrs :: %{
                required(:action) => String.t(),
                required(:resource_type) => String.t(),
                required(:resource_id) => String.t(),
                optional(:metadata) => map()
              }
            ) :: {:ok, struct()} | {:error, term()}

  @callback notify(
              group_id :: binary(),
              subject :: String.t(),
              body :: String.t(),
              metadata :: map()
            ) :: :ok | {:error, term()}

  @callback notification_assignment(Instance.t(), Notification.source()) ::
              {:ok, map()} | {:error, term()}
  @callback capture_notification_routing(Instance.t(), Notification.source()) ::
              {:ok, map() | :unconfigured} | {:error, term()}
  @callback put_notification_assignment(Instance.t(), Notification.source(), map()) ::
              {:ok, map()} | {:error, term()}
  @callback deactivate_notification_resource(Instance.t(), Notification.source()) ::
              {:ok, :inactive | :unconfigured} | {:error, term()}
  @callback reactivate_notification_resource(Instance.t(), Notification.source()) ::
              {:ok, :active} | {:error, term()}
  @callback retire_notification_resource(Instance.t(), Notification.source()) ::
              {:ok, :retired | :unconfigured} | {:error, term()}
  @callback publish_notification_event(Instance.t(), Notification.source(), Notification.event()) ::
              Notification.report_result()
  @callback report_notification_condition(
              Instance.t(),
              Notification.source(),
              Notification.condition()
            ) ::
              Notification.report_result()

  @callback list_connection_events(connection_id :: binary(), opts :: keyword()) :: [struct()]

  @callback connection_summary(connection_id :: binary()) :: map()

  @callback connector_schema(connection_id :: binary()) ::
              {:ok, map()} | :not_supported | {:error, term()}

  @callback broadcast(topic :: String.t(), message :: term()) :: :ok | {:error, term()}

  @callback subscribe(topic :: String.t()) :: :ok | {:error, term()}

  @callback topology() :: :standalone | :distributed

  @doc """
  Runs a prompt through the platform's Intelligence.Runner without a user context.

  `messages` is a list of `%{"role" => "user" | "assistant", "content" => text}` maps.
  `opts` accepts `:system`, `:tools` (`:none` | `:all` | list), and `:model`.
  Returns `{:ok, text}` or `{:error, :no_provider}` when no AI provider is configured.
  """
  @callback run_intelligence(messages :: [map()], opts :: keyword()) ::
              {:ok, String.t()} | {:error, term()}

  @callback list_available_locations(tool_id :: binary()) :: [String.t()]

  @callback get_artifact(actor_id :: binary(), instance_id :: binary(), artifact_id :: binary()) ::
              {:ok, map()} | {:error, term()}

  @callback list_artifacts(
              actor_id :: binary(),
              instance_id :: binary(),
              resource_type :: String.t(),
              resource_id :: String.t()
            ) :: {:ok, [map()]} | {:error, term()}

  @callback download_artifact(
              actor_id :: binary(),
              instance_id :: binary(),
              artifact_id :: binary()
            ) :: {:ok, binary(), map()} | {:error, term()}

  @callback store_artifact(
              actor_id :: binary(),
              instance_id :: binary(),
              resource_type :: String.t(),
              resource_id :: String.t(),
              attrs :: map()
            ) :: {:ok, map()} | {:error, term()}
end
