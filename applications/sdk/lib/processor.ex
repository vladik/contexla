defmodule Contexla.Applications.Sdk.Processor do
  @moduledoc """
  Convention and optional behaviour for Application Processors.

  A Processor is the building block of a Pipeline: a pure function that
  transforms input to output with no side effects, no Oban, no Ecto.

  ## Rules

  - Input and output are plain maps
  - No external service calls, no database writes, no process spawning
  - Three possible return values:
    - `{:ok, output}`    — step succeeded, pipeline continues with output
    - `{:halt, output}`  — stop pipeline early without error (e.g. short-circuit on cache hit)
    - `{:error, reason}` — step failed, pipeline stops and the Oban job retries

  ## Using the behaviour (optional)

  The `@behaviour` adds compile-time verification that the callback is implemented:

      defmodule MyApp.Processors.ParseDocument do
        @behaviour Contexla.Applications.Sdk.Processor

        @impl true
        def run(%{"raw" => raw}, _context) do
          case parse(raw) do
            {:ok, parsed} -> {:ok, %{"parsed" => parsed}}
            {:error, reason} -> {:error, reason}
          end
        end
      end

  ## Without the behaviour

  Any module with `def run(input, context)` is a valid processor step.
  The behaviour is optional — use it for explicit documentation and
  compile-time checking, skip it to keep modules lighter.

  ## Testing

  Because processors are pure functions they require no test setup:

      test "upcases value" do
        assert {:ok, %{"result" => "HELLO"}} =
                 MyProcessor.run(%{"value" => "hello"}, %{})
      end
  """

  @doc """
  Transforms input, returning updated output or a stop signal.
  Receives the accumulated pipeline state and a shared read-only context.
  """
  @callback run(input :: map(), context :: map()) ::
              {:ok, output :: map()}
              | {:halt, output :: map()}
              | {:error, reason :: term()}
end
