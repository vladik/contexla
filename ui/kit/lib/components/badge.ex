defmodule Contexla.UI.Kit.Badge do
  use Phoenix.Component

  attr(:variant, :string,
    default: "default",
    values: ~w(default neutral primary success warning danger)
  )

  attr(:rest, :global)

  slot(:inner_block, required: true)

  def badge(assigns) do
    ~H"""
    <span
      class={[
        "inline-flex items-center rounded-full px-2 h-[18px] text-[11px] font-medium leading-none",
        variant_class(@variant)
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </span>
    """
  end

  defp variant_class(v) when v in ["default", "neutral"], do: "bg-surface-raised text-text-muted"
  defp variant_class("primary"), do: "bg-primary/10 text-primary"

  defp variant_class("success"),
    do: "bg-emerald-50 text-emerald-700 dark:bg-emerald-950 dark:text-emerald-400"

  defp variant_class("warning"),
    do: "bg-amber-50 text-amber-700 dark:bg-amber-950 dark:text-amber-400"

  defp variant_class("danger"), do: "bg-red-50 text-red-700 dark:bg-red-950 dark:text-red-400"
  defp variant_class(_), do: "bg-surface-raised text-text-muted"
end
