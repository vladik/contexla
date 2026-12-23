defmodule Contexla.UI.Kit.Badge do
  use Phoenix.Component

  attr :variant, :string, default: "default",
    values: ~w(default primary success warning danger)
  attr :rest, :global

  slot :inner_block, required: true

  def badge(assigns) do
    ~H"""
    <span class={["inline-flex items-center rounded-full px-2 h-[18px] text-[11px] font-medium leading-none", variant_class(@variant)]} {@rest}>
      {render_slot(@inner_block)}
    </span>
    """
  end

  defp variant_class("default"), do: "bg-surface-raised text-text-muted"
  defp variant_class("primary"), do: "bg-primary/10 text-primary"
  defp variant_class("success"), do: "bg-emerald-500/10 text-emerald-600"
  defp variant_class("warning"), do: "bg-amber-500/10 text-amber-600"
  defp variant_class("danger"), do: "bg-red-500/10 text-red-600"
  defp variant_class(_), do: "bg-surface-raised text-text-muted"
end
