defmodule Contexla.Applications.Sdk.Pipeline do
  @moduledoc """
  Runs a sequence of Processors within a single Oban job.

  Each step receives the output of the previous step plus a shared context map.
  The pipeline short-circuits on the first `{:error, reason}` or `{:halt, output}`.

  ## When to use a Pipeline

  Use a Pipeline when all steps are:
  - Fast and cheap to re-run from the beginning
  - Part of a single logical operation
  - Expected to complete within the job's timeout budget

  For steps that are expensive (OCR, external API, file generation), or that need
  independent retry budgets, chain workers instead — each step gets its own Oban job.

  ## Return values

  - `{:ok, output}`     — all steps succeeded, `output` is the last step's return
  - `{:halted, output}` — a step returned `{:halt, output}`, stopped early (not an error)
  - `{:error, reason}`  — a step failed; the Oban job will retry from step 1

  ## Example

      alias Contexla.Applications.Sdk.Pipeline

      Pipeline.run(
        [
          &ValidateStep.run/2,
          &TransformStep.run/2,
          &EnrichStep.run/2
        ],
        %{"record_id" => id},
        %{instance_id: instance_id}
      )

  ## Steps as anonymous functions

  Steps do not have to be named processor modules:

      Pipeline.run(
        [
          fn acc, _ctx -> {:ok, Map.put(acc, "ts", DateTime.utc_now())} end,
          &MyProcessor.run/2
        ],
        input
      )
  """

  @type step :: (map(), map() -> {:ok, map()} | {:halt, map()} | {:error, term()})
  @type result :: {:ok, map()} | {:halted, map()} | {:error, term()}

  @spec run([step()], map(), map()) :: result()
  def run(steps, initial \\ %{}, context \\ %{}) do
    Enum.reduce_while(steps, {:ok, initial}, fn step, {:ok, acc} ->
      case step.(acc, context) do
        {:ok, output} -> {:cont, {:ok, output}}
        {:halt, output} -> {:halt, {:halted, output}}
        {:error, _} = err -> {:halt, err}
      end
    end)
  end
end
