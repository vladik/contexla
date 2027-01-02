defmodule Contexla.Platform.Delivery.Owner do
  @moduledoc """
  Contract implemented by trusted platform owners of outbound delivery intent.

  The worker resolves the owner from the persisted resource type using explicit
  platform configuration. Owners validate caller access at their public boundary.
  Lock the owner before the delivery row when owner state participates in a decision.
  """

  alias Contexla.Platform.Delivery.{Attempt, Record}
  alias Contexla.Platform.Identity.UserContext

  @callback resource_type() :: String.t()
  @callback lock_resource(Record.t()) :: {:ok, term()} | nil
  @callback eligible(Record.t(), term(), DateTime.t()) :: {:ok, term()} | {:error, atom()}
  @callback prepare(Record.t()) :: {:ok, tuple()} | {:error | :permanent_failure, atom()}
  @callback accepted_marker(Record.t()) :: String.t() | nil
  @callback after_accept(Record.t(), Attempt.t(), DateTime.t()) :: term()
  @callback redelivery_options(UserContext.t(), Record.t(), term(), DateTime.t()) ::
              {:ok, UserContext.t(), pos_integer()} | {:error, atom()}
end
