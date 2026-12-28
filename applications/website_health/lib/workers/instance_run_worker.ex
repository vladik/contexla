defmodule Contexla.Applications.WebsiteHealth.Workers.InstanceRunWorker do
  @moduledoc "Fans out one RunWorker per Monitor for an instance. Triggered by run_all_monitors."

  use Contexla.Applications.Sdk.Worker,
    queue: :website_health_default,
    max_attempts: 1,
    unique: [period: 300, states: [:available, :scheduled, :executing], keys: [:instance_id]]

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.WebsiteHealth.Monitors
  alias Contexla.Applications.WebsiteHealth.Workers.RunWorker

  @impl true
  def perform(%Job{args: %{"instance_id" => instance_id, "actor_id" => actor_id}}) do
    monitors = Monitors.list(instance_id)

    if monitors == [] do
      :ok
    else
      Enum.each(monitors, fn monitor ->
        Runtime.enqueue(RunWorker, %{
          "instance_id" => instance_id,
          "actor_id" => actor_id,
          "monitor_id" => monitor.id
        })
      end)

      :ok
    end
  end
end
