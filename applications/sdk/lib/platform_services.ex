defmodule Contexla.Applications.Sdk.PlatformServices do
  @moduledoc """
  Host-side service contract consumed by `Contexla.Applications.Sdk.Runtime`.

  A platform implementation is injected at runtime. Concrete Applications
  compile only against this SDK contract.
  """

  alias Contexla.Applications.Sdk.Instance

  @callback create_instance(binary(), map()) :: {:ok, Instance.t()} | {:error, term()}
  @callback get_instance(binary(), binary()) :: {:ok, Instance.t()} | {:error, term()}
  @callback update_instance_config(binary(), binary(), map()) ::
              {:ok, Instance.t()} | {:error, term()}

  @callback invoke_operation(binary(), binary(), binary(), map(), keyword()) :: term()
  @callback enqueue(module(), map(), keyword()) :: {:ok, struct()} | {:error, term()}

  @callback connection_read(connection_id :: binary(), path_template :: String.t(), entity_ref :: String.t() | nil) ::
              {:ok, map()} | {:error, term()}

  @callback connection_read_all(connection_id :: binary(), path_template :: String.t(), opts :: keyword()) ::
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

  @callback connection_write(connection_id :: binary(), path_template :: String.t(), params :: map()) ::
              {:ok, map()} | {:error, term()}

  @callback request_tool(binary(), binary(), binary(), binary(), map(), keyword()) ::
              {:ok, struct()} | {:error, term()}

  @callback get_tool_invocation(binary(), binary(), binary()) ::
              {:ok, struct()} | {:error, term()}

  @callback create_schedule(actor_id :: binary(), instance_id :: binary(), attrs :: map()) ::
              {:ok, struct()} | {:error, term()}

  @callback list_schedules(instance_id :: binary(), resource_id :: String.t() | nil) ::
              [struct()]

  @callback update_schedule(actor_id :: binary(), instance_id :: binary(), schedule_id :: binary(), attrs :: map()) ::
              {:ok, struct()} | {:error, term()}

  @callback delete_schedule(actor_id :: binary(), instance_id :: binary(), schedule_id :: binary()) ::
              {:ok, struct()} | {:error, term()}

  @callback create_maintenance_window(actor_id :: binary(), instance_id :: binary(), resource_id :: String.t(), attrs :: map()) ::
              {:ok, struct()} | {:error, term()}

  @callback list_maintenance_windows(instance_id :: binary(), resource_id :: String.t()) ::
              [struct()]

  @callback delete_maintenance_window(actor_id :: binary(), instance_id :: binary(), window_id :: binary()) ::
              {:ok, struct()} | {:error, term()}

  @callback in_maintenance?(instance_id :: binary(), resource_id :: String.t()) :: boolean()

  # Optional callbacks — added after the initial contract. Implementations that
  # predate these (e.g. test doubles) are not required to define them.
  @optional_callbacks record_audit_event: 3,
                      notify: 4,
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
                      list_identity_profiles: 1,
                      get_identity_profile: 2,
                      list_session_profiles: 1,
                      get_session_profile: 2,
                      list_browser_scenarios: 1,
                      get_browser_scenario: 2

  @callback workflow_start(type :: String.t(), opts :: keyword()) ::
              {:ok, struct()} | {:error, term()}

  @callback workflow_fan_out(run_id :: binary(), jobs :: [struct()]) ::
              {:ok, struct()} | {:error, term()}

  @callback workflow_step_done(run_id :: binary()) ::
              {:ok, struct(), :done | :in_progress} | {:error, term()}

  @callback workflow_step_failed(run_id :: binary(), reason :: term()) ::
              {:ok, struct()} | {:error, term()}

  @callback list_identity_profiles(instance_id :: binary()) :: [map()]
  @callback get_identity_profile(instance_id :: binary(), identity_id :: binary()) ::
              {:ok, map()} | {:error, :not_found}

  @callback list_session_profiles(instance_id :: binary()) :: [map()]
  @callback get_session_profile(instance_id :: binary(), session_id :: binary()) ::
              {:ok, map()} | {:error, :not_found}

  @callback list_browser_scenarios(instance_id :: binary()) :: [map()]
  @callback get_browser_scenario(instance_id :: binary(), scenario_id :: binary()) ::
              {:ok, map()} | {:error, :not_found}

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
            ) :: :ok

  @callback list_connection_events(connection_id :: binary(), opts :: keyword()) :: [struct()]

  @callback connection_summary(connection_id :: binary()) :: map()

  @callback connector_schema(connection_id :: binary()) ::
              {:ok, map()} | :not_supported | {:error, term()}

  @callback broadcast(topic :: String.t(), message :: term()) :: :ok | {:error, term()}

  @callback subscribe(topic :: String.t()) :: :ok | {:error, term()}

  @callback topology() :: :standalone | :distributed
end
