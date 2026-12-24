defmodule Contexla.Platform.Topology do
  @moduledoc "Deployment topology declared for this installation."

  @type t :: :standalone | :distributed

  @spec current() :: t()
  def current, do: Application.get_env(:contexla, :topology, :standalone)

  @spec standalone?() :: boolean()
  def standalone?, do: current() == :standalone

  @spec distributed?() :: boolean()
  def distributed?, do: current() == :distributed

  @doc "Returns true when a package topology requirement is satisfied by the current topology."
  @spec compatible?(atom()) :: boolean()
  def compatible?(:any), do: true
  def compatible?(topology), do: topology == current()
end
