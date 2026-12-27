defmodule Contexla.Platform.Scheduling do
  @moduledoc "Public facade for scheduled operations and maintenance windows."

  alias Contexla.Platform.Scheduling.{Operations, Maintenance}

  defdelegate create_operation(ctx, instance_id, attrs), to: Operations, as: :create
  defdelegate list_operations(instance_id), to: Operations, as: :list_for_instance

  defdelegate list_operations_for_resource(instance_id, resource_id),
    to: Operations,
    as: :list_for_resource

  defdelegate update_operation(ctx, id, instance_id, attrs), to: Operations, as: :update
  defdelegate delete_operation(ctx, id, instance_id), to: Operations, as: :delete
  defdelegate toggle_operation(ctx, id, instance_id, enabled), to: Operations, as: :toggle
  defdelegate due_now(), to: Operations

  defdelegate create_maintenance_window(ctx, instance_id, attrs), to: Maintenance, as: :create
  defdelegate list_maintenance_windows(instance_id), to: Maintenance, as: :list_for_instance

  defdelegate list_maintenance_windows_for_resource(instance_id, resource_id),
    to: Maintenance,
    as: :list_for_resource

  defdelegate delete_maintenance_window(ctx, id, instance_id), to: Maintenance, as: :delete
  defdelegate in_maintenance?(instance_id, resource_id), to: Maintenance
end
