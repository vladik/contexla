defmodule Contexla.Platform.Delivery do
  @moduledoc """
  Durable outbound delivery infrastructure shared by platform resource owners.
  Each owner validates its own resource and destination and supplies transport input.
  """

  alias Contexla.Platform.Delivery.{Engine, Record}
  alias Contexla.Platform.Repo

  def send(id, cycle) do
    case Repo.get(Record, id) do
      %Record{resource_type: type} -> Engine.send(Engine.owner(type), id, cycle, Engine.now())
      nil -> :ok
    end
  end
end
