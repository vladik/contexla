defmodule Contexla.Applications.Sdk.Test.RuntimeTest do
  use ExUnit.Case, async: false

  alias Contexla.Applications.Sdk.Runtime

  defmodule FakeRepo do
  end

  defmodule FakePlatform do
    @behaviour Contexla.Applications.Sdk.PlatformServices

    @impl true
    def create_instance(actor_id, attrs), do: {:created, actor_id, attrs}

    @impl true
    def get_instance(actor_id, instance_id), do: {:instance, actor_id, instance_id}

    @impl true
    def update_instance_config(actor_id, instance_id, config),
      do: {:updated, actor_id, instance_id, config}

    @impl true
    def invoke_operation(actor_id, instance_id, operation_id, input, options),
      do: {:operation, actor_id, instance_id, operation_id, input, options}

    @impl true
    def enqueue(worker, args, options), do: {:job, worker, args, options}

    @impl true
    def gateway_read(connection_id, path_template, entity_ref),
      do: {:gateway, connection_id, path_template, entity_ref}

    @impl true
    def gateway_read_all(connection_id, path_template, opts),
      do: {:gateway_all, connection_id, path_template, opts}

    @impl true
    def connection_health(connection_id), do: {:healthy, connection_id}

    @impl true
    def list_connections, do: []

    @impl true
    def gateway_write(connection_id, path_template, params),
      do: {:write, connection_id, path_template, params}

    @impl true
    def request_tool(actor_id, instance_id, tool_id, tool_version, input, opts),
      do: {:tool, actor_id, instance_id, tool_id, tool_version, input, opts}

    @impl true
    def get_tool_invocation(actor_id, instance_id, invocation_id),
      do: {:invocation, actor_id, instance_id, invocation_id}

    @impl true
    def create_schedule(actor_id, instance_id, attrs),
      do: {:schedule, actor_id, instance_id, attrs}

    @impl true
    def list_schedules(instance_id, resource_id), do: [{instance_id, resource_id}]

    @impl true
    def update_schedule(actor_id, instance_id, schedule_id, attrs),
      do: {:updated_schedule, actor_id, instance_id, schedule_id, attrs}

    @impl true
    def delete_schedule(actor_id, instance_id, schedule_id),
      do: {:deleted_schedule, actor_id, instance_id, schedule_id}

    @impl true
    def create_maintenance_window(actor_id, instance_id, resource_id, attrs),
      do: {:maintenance, actor_id, instance_id, resource_id, attrs}

    @impl true
    def list_maintenance_windows(instance_id, resource_id), do: [{instance_id, resource_id}]

    @impl true
    def delete_maintenance_window(actor_id, instance_id, window_id),
      do: {:deleted_window, actor_id, instance_id, window_id}

    @impl true
    def in_maintenance?(instance_id, resource_id), do: {instance_id, resource_id}
  end

  setup do
    previous = Application.get_env(:contexla_application_sdk, :services)

    Application.put_env(:contexla_application_sdk, :services, %{
      platform: FakePlatform,
      repo: FakeRepo
    })

    on_exit(fn ->
      if previous do
        Application.put_env(:contexla_application_sdk, :services, previous)
      else
        Application.delete_env(:contexla_application_sdk, :services)
      end
    end)
  end

  test "exposes named runtime services without dynamic platform calls" do
    assert Runtime.repo!() == FakeRepo

    assert Runtime.create_instance("actor", %{"name" => "Example"}) ==
             {:created, "actor", %{"name" => "Example"}}

    assert Runtime.get_instance("actor", "instance") ==
             {:instance, "actor", "instance"}

    assert Runtime.update_instance_config("actor", "instance", %{"mode" => "safe"}) ==
             {:updated, "actor", "instance", %{"mode" => "safe"}}

    assert Runtime.invoke_operation("actor", "instance", "operation", %{}, approved: true) ==
             {:operation, "actor", "instance", "operation", %{}, [approved: true]}

    assert Runtime.enqueue(__MODULE__, %{"id" => "run"}, schedule_in: 1) ==
             {:job, __MODULE__, %{"id" => "run"}, [schedule_in: 1]}
  end

  test "raises clearly when the host omitted a required service" do
    Application.put_env(:contexla_application_sdk, :services, %{repo: FakeRepo})

    assert_raise KeyError, fn ->
      Runtime.get_instance("actor", "instance")
    end
  end
end
