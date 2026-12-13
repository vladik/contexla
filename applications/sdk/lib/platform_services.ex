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

  @callback get_artifact(binary(), binary()) :: {:ok, struct()} | {:error, term()}
  @callback list_artifacts(binary(), binary()) :: [struct()]
  @callback artifact_path(struct()) :: Path.t()

  @callback invoke_operation(binary(), binary(), binary(), map(), keyword()) :: term()
  @callback enqueue(module(), map(), keyword()) :: {:ok, struct()} | {:error, term()}

  @callback import_source(actor_id :: binary(), instance_id :: binary(), contract :: String.t(), path :: Path.t(), opts :: keyword()) ::
              {:ok, struct()} | {:error, term()}

  @callback gateway_read(connection_id :: binary(), path_template :: String.t(), entity_ref :: String.t() | nil) ::
              {:ok, map()} | {:error, term()}

  @callback gateway_read_all(connection_id :: binary(), path_template :: String.t(), opts :: keyword()) ::
              {:ok,
               %{
                 items: list(),
                 pages: non_neg_integer(),
                 fetched_at: DateTime.t(),
                 truncated: boolean()
               }}
              | {:error, term()}

  @callback connection_health(binary()) ::
              {:healthy, nil} | {:degraded, map()} | {:unavailable, atom()}

  @callback list_connections() :: [map()]

  @callback gateway_write(connection_id :: binary(), path_template :: String.t(), params :: map()) ::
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
end
