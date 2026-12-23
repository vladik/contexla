defmodule Contexla.Platform.BundleRegistry.Runtime do
  @moduledoc """
  Runtime queries for active platform capabilities.
  """

  @doc """
  Returns the set of location tags currently active across all Oban queues.

  A tag is active when at least one queue named `<base>_<tag>` is running AND
  the corresponding base queue `<base>` is also running. This distinguishes
  location variants from base queues that happen to contain underscores.

  Returns an empty list when no location-tagged queues are detected — i.e. the
  platform is running as a single-location node.
  """
  @spec available_locations() :: [String.t()]
  def available_locations do
    case Oban.check_all_queues() do
      queues when is_list(queues) ->
        all_names = MapSet.new(queues, fn q -> to_string(q.queue) end)

        all_names
        |> Enum.flat_map(fn name ->
          parts = String.split(name, "_", trim: true)

          if length(parts) >= 2 do
            suffix = List.last(parts)
            base = parts |> Enum.drop(-1) |> Enum.join("_")
            if MapSet.member?(all_names, base), do: [suffix], else: []
          else
            []
          end
        end)
        |> Enum.uniq()
        |> Enum.sort()

      _ ->
        []
    end
  end
end
