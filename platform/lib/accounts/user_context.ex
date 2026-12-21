defmodule Contexla.Platform.Accounts.UserContext do
  @moduledoc """
  Carries context about the user making a call throughout the platform.

  Every public domain function that requires an authenticated caller accepts
  a UserContext. Pattern matching on `%UserContext{user: %User{}}` enforces
  that a real authenticated user is present before the function runs.

  Extend this struct as the platform grows — locale, region, timezone,
  impersonation, and permission flags all belong here.
  """

  alias Contexla.Platform.Accounts.User

  defstruct user: nil

  @type t :: %__MODULE__{user: %User{} | nil}

  @doc "Creates a UserContext for the given user. Returns nil if no user is given."
  def for_user(%User{} = user) do
    %__MODULE__{user: user}
  end

  def for_user(nil), do: nil
end
