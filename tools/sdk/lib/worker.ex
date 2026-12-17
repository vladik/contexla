defmodule Contexla.Tools.Sdk.Worker do
  @moduledoc """
  Base module for Oban workers in Contexla tools.

  Tool workers should use this instead of `Oban.Worker` directly:

      use Contexla.Tools.Sdk.Worker, queue: :html_parser, max_attempts: 3
  """

  defmacro __using__(opts) do
    quote do
      use Oban.Worker, unquote(opts)
      alias Oban.Job
    end
  end
end
