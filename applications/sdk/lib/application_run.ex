defmodule Contexla.Applications.Sdk.ApplicationRun do
  @moduledoc """
  Shared lifecycle helpers for application-owned durable run executors.

  Provides a uniform safety net so every executor handles exceptions the same
  way without duplicating rescue/catch blocks.
  """

  @doc """
  Wraps executor work with a rescue/catch safety net.

  Calls `fun.()` and returns its result. On any unhandled exception or throw,
  calls `on_error.(reason)` and returns its result.

  `on_error` is typically the executor's private `fail/2` wrapped in an
  anonymous function so the run record is updated before returning.

  ## Example

      defp execute_safely(run) do
        ApplicationRun.perform_safely(
          fn -> execute(run) end,
          fn reason -> fail(run, reason) end
        )
      end
  """
  @spec perform_safely(fun :: (-> term()), on_error :: (term() -> term())) :: term()
  def perform_safely(fun, on_error) when is_function(fun, 0) and is_function(on_error, 1) do
    fun.()
  rescue
    e -> on_error.({:exception, Exception.message(e)})
  catch
    kind, reason -> on_error.({kind, reason})
  end
end
