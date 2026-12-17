defmodule Contexla.Applications.DigitalEstateAssessment.Workers.AssessmentWorker do
  @moduledoc "Thin durable worker for one Assessment Run."

  use Contexla.Applications.Sdk.Worker, queue: :contexla_estate_default, max_attempts: 3

  @impl true
  def perform(%Job{args: %{"assessment_run_id" => run_id}}) do
    Contexla.Applications.DigitalEstateAssessment.Executor.perform(run_id)
  end
end
