defmodule Contexla.Platform.Background.Worker do
  @moduledoc "Single import point for Oban.Worker across the platform."

  defmacro __using__(opts) do
    quote do
      use Oban.Worker, unquote(opts)
      alias Oban.Job
    end
  end
end
