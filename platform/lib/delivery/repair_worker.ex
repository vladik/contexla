defmodule Contexla.Platform.Delivery.RepairWorker do
  use Contexla.Platform.Execution.Worker, queue: :default, max_attempts: 1

  alias Contexla.Platform.Delivery.Engine

  @impl true
  def perform(%Job{}) do
    if Enum.any?(Engine.repair(Engine.now()), &match?({:error, _}, &1)),
      do: {:error, :delivery_repair_incomplete},
      else: :ok
  end
end
