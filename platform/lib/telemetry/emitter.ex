defmodule Contexla.Platform.Telemetry.Emitter do
  @moduledoc "Emit telemetry events without calling :telemetry directly."

  @spec emit(list(atom()), map(), map()) :: :ok
  def emit(event, measurements \\ %{}, metadata \\ %{}) do
    :telemetry.execute(event, measurements, metadata)
  end
end
