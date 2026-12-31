defmodule Contexla.UI.Kit do
  @moduledoc """
  Route-independent UI primitives shared by the Contexla platform and trusted
  Application packages.

  This package deliberately contains no platform routes, repositories,
  authentication, or Application domain logic.
  """

  def live_view do
    quote do
      use Phoenix.LiveView
      unquote(html_helpers())
    end
  end

  def html do
    quote do
      use Phoenix.Component
      unquote(html_helpers())
    end
  end

  defmacro __using__(which) when which in [:live_view, :html] do
    apply(__MODULE__, which, [])
  end

  defp html_helpers do
    quote do
      import Contexla.UI.Kit.Avatar
      import Contexla.UI.Kit.Badge
      import Contexla.UI.Kit.Button
      import Contexla.UI.Kit.Header
      import Contexla.UI.Kit.Icon
      import Contexla.UI.Kit.IconPicker
      import Contexla.UI.Kit.Input
      import Contexla.UI.Kit.List
      import Contexla.UI.Kit.Modal
      import Contexla.UI.Kit.MultiSelect
      import Contexla.UI.Kit.Table
      import Contexla.UI.Kit.Tabs
      import Contexla.UI.Kit.TagInput
      import Contexla.UI.Kit.Toast
      import Contexla.UI.Kit.Tooltip
    end
  end
end
