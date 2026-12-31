defmodule Contexla.UI.Kit.MultiSelect do
  @moduledoc "Compact multi-select checklist disclosure for filtering."
  use Phoenix.Component
  import Contexla.UI.Kit.Icon

  attr(:id, :string, required: true)
  attr(:label, :string, required: true)
  attr(:icon, :string, default: nil)
  attr(:options, :list, default: [])
  # list of %{value: string, label: string}
  attr(:selected_values, :list, default: [])
  attr(:event, :string, default: "selection_changed")
  attr(:target, :any, default: nil)

  @doc """
  A compact multi-select dropdown backed by a checkbox list inside a details/summary
  disclosure. The parent LiveView handles the `event` phx-change with params
  `%{"values" => [v1, v2]}`. An empty selection sends `%{"values" => [""]}` (from
  the hidden guard input); filter with `Enum.reject(&(&1 == ""))` in the handler.

  No internal clear button — the caller owns toolbar-level clearing.
  """
  def multi_select(assigns) do
    ~H"""
    <details id={@id} class="relative">
      <summary class="flex cursor-pointer list-none items-center gap-1.5 rounded-lg border border-border bg-surface px-3 py-1.5 text-sm transition-colors hover:bg-surface-raised [&::-webkit-details-marker]:hidden">
        <.icon :if={@icon} name={@icon} class="size-4 shrink-0 text-text-muted" />
        <span class={if @selected_values == [], do: "text-text-muted", else: "font-medium text-text"}>
          {@label}
        </span>
        <span
          :if={@selected_values != []}
          class="inline-flex min-w-[1.25rem] items-center justify-center rounded-full bg-primary-subtle px-1.5 py-0.5 text-xs font-medium text-primary"
        >
          {length(@selected_values)}
        </span>
        <.icon name="hero-chevron-down" class="size-3.5 text-text-muted" />
      </summary>

      <div class="absolute start-0 top-full z-50 mt-1 min-w-[14rem] rounded-xl border border-border bg-surface py-1 shadow-lg">
        <form id={@id <> "-form"} phx-change={@event} phx-target={@target}>
          <%!-- Ensures "values" key is present when no checkbox is checked. --%>
          <input type="hidden" name="values[]" value="" />
          <div class="max-h-64 overflow-y-auto">
            <label
              :for={opt <- @options}
              class="flex cursor-pointer items-center gap-2.5 px-3 py-1.5 text-sm text-text hover:bg-surface-raised"
            >
              <input
                type="checkbox"
                name="values[]"
                value={opt.value}
                checked={opt.value in @selected_values}
                class="size-3.5 rounded border-border text-primary focus:ring-primary"
              />
              {opt.label}
            </label>
          </div>
          <p :if={@options == []} class="px-3 py-1.5 text-xs text-text-muted">No options.</p>
        </form>
      </div>
    </details>
    """
  end
end
