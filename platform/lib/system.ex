defmodule Contexla.Platform.System do
  @moduledoc "Public door for platform operational capabilities."

  alias Contexla.Platform.System.{Settings, Diagnostics, Monitoring, SupportBundles}

  defdelegate get_setting(key), to: Settings, as: :get
  defdelegate set_setting(key, value), to: Settings, as: :set

  defdelegate check(), to: Diagnostics

  defdelegate snapshot(scope), to: Monitoring
  defdelegate support_snapshot(scope), to: Monitoring

  defdelegate generate_support_bundle(scope), to: SupportBundles, as: :generate
end
