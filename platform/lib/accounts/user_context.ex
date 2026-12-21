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

  defstruct user: nil, role: nil, is_owner: false

  @type t :: %__MODULE__{user: %User{} | nil, role: :admin | :operator | nil, is_owner: boolean()}

  @doc "Creates a UserContext for the given user. Returns nil if no user is given."
  def for_user(%User{} = user) do
    %__MODULE__{user: user, role: user.role, is_owner: user.is_owner}
  end

  def for_user(nil), do: nil
end
