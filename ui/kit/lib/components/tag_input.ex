defmodule Contexla.UI.Kit.TagInput do
  use Phoenix.Component
  import Contexla.UI.Kit.Icon

  # ── Text mode (existing) ───────────────────────────────────────────────────

  attr(:id, :string, required: true)
  attr(:tags, :list, default: [])
  attr(:label, :string, default: nil)
  attr(:placeholder, :string, default: "Type a tag and press Enter")
  attr(:target, :any, default: nil)

  # ── Catalog mode (new, optional) ──────────────────────────────────────────
  # Pass suggestions (list of %{id, name}) to activate catalog mode.
  # In catalog mode, chips use assigned_tags (structs with :id and :name),
  # and emit assign_tag / remove_catalog_tag / create_and_assign_tag events.
  attr(:suggestions, :list, default: nil)
  attr(:assigned_tags, :list, default: [])
  attr(:filter_value, :string, default: "")
  attr(:open, :boolean, default: false)
  attr(:create_name, :string, default: nil)

  @doc """
  A tag chip input.

  ## Text mode (default)

  The parent LiveView must handle `add_tag` and `remove_tag` events.

  `add_tag` fires on form submit (Enter key) with params `%{"tag" => text}`.
  `remove_tag` fires on button click with params `%{"tag" => text}`.

  The input clears on Enter because the form is re-keyed by tag count — LiveView
  destroys and recreates the form DOM when the tag count changes.

  ## Catalog mode

  Activated by passing `suggestions` (a list of %{id: id, name: name} maps).
  The parent LiveView handles these events:

  - `filter_catalog_tags` — phx-change with params `%{"filter" => text}`
  - `assign_tag` — phx-click with params `%{"tag_id" => id}`
  - `remove_catalog_tag` — phx-click with params `%{"tag_id" => id}`
  - `create_and_assign_tag` — phx-click with params `%{"name" => name}`
  - `dismiss_catalog_tags` — phx-keydown (Escape key only)

  The caller owns catalog filtering: preload `suggestions` from the catalog,
  filter them in memory on `filter_catalog_tags`, and pass the filtered list back.
  Pass `assigned_tags` for the current chips; pass `filter_value` for the
  controlled input (clear it after a successful mutation).
  """
  def tag_input(%{suggestions: nil} = assigns) do
    ~H"""
    <div id={@id}>
      <span :if={@label} class="mb-1.5 block text-sm font-medium text-text-muted">{@label}</span>
      <div class="flex min-h-[2.5rem] flex-wrap items-center gap-1.5 rounded-lg border border-border bg-surface px-2.5 py-1.5 transition-colors focus-within:border-primary">
        <span
          :for={tag <- @tags}
          class="inline-flex items-center gap-0.5 rounded-md bg-surface-raised px-2 py-0.5 text-sm text-text"
        >
          {tag}
          <button
            type="button"
            phx-click="remove_tag"
            phx-value-tag={tag}
            phx-target={@target}
            class="ml-0.5 text-text-muted hover:text-text focus:outline-none"
            aria-label={"Remove #{tag}"}
          >
            <.icon name="hero-x-mark" class="size-3" />
          </button>
        </span>
        <%!-- Re-keyed by tag count so LiveView recreates the input after each add, clearing it. --%>
        <form
          id={"#{@id}-input-#{length(@tags)}"}
          phx-submit="add_tag"
          phx-target={@target}
          class="min-w-[8rem] flex-1"
        >
          <input
            type="text"
            name="tag"
            placeholder={if @tags == [], do: @placeholder, else: ""}
            autocomplete="off"
            class="w-full bg-transparent text-sm text-text outline-none placeholder:text-text-muted"
          />
        </form>
      </div>
    </div>
    """
  end

  def tag_input(assigns) do
    ~H"""
    <div id={@id}>
      <span :if={@label} class="mb-1.5 block text-sm font-medium text-text-muted">{@label}</span>
      <div class="flex min-h-[2.5rem] flex-wrap items-center gap-1.5 rounded-lg border border-border bg-surface px-2.5 py-1.5 transition-colors focus-within:border-primary">
        <span
          :for={tag <- @assigned_tags}
          class="inline-flex items-center gap-0.5 rounded-md bg-surface-raised px-2 py-0.5 text-sm text-text"
        >
          {tag.name}
          <button
            type="button"
            phx-click="remove_catalog_tag"
            phx-value-tag_id={tag.id}
            phx-target={@target}
            class="ml-0.5 text-text-muted hover:text-text focus:outline-none"
            aria-label={"Remove #{tag.name}"}
          >
            <.icon name="hero-x-mark" class="size-3" />
          </button>
        </span>

        <div class="relative min-w-[8rem] flex-1">
          <div class="flex items-center">
            <form
              id={"#{@id}-filter-form"}
              phx-change="filter_catalog_tags"
              phx-submit="submit_catalog_tag"
              phx-target={@target}
              class="flex-1"
            >
              <input
                id={"#{@id}-filter"}
                type="text"
                name="filter"
                value={@filter_value}
                placeholder={if @assigned_tags == [], do: @placeholder, else: "Add a tag…"}
                phx-debounce="150"
                phx-keydown="dismiss_catalog_tags"
                phx-key="Escape"
                phx-target={@target}
                autocomplete="off"
                class="w-full bg-transparent text-sm text-text outline-none placeholder:text-text-muted"
              />
            </form>
            <button
              type="button"
              phx-click="toggle_catalog_tags"
              phx-target={@target}
              class="ml-1 shrink-0 text-text-muted hover:text-text focus:outline-none"
              aria-label="Show tag suggestions"
            >
              <.icon name="hero-chevron-down" class="size-3.5" />
            </button>
          </div>

          <div
            :if={show_dropdown?(@open, @filter_value)}
            class="absolute start-0 top-full z-50 mt-1 min-w-[14rem] max-w-xs rounded-xl border border-border bg-surface py-1 shadow-lg"
          >
            <button
              :for={tag <- @suggestions}
              type="button"
              phx-click="assign_tag"
              phx-value-tag_id={tag.id}
              phx-target={@target}
              class="flex w-full items-center px-3 py-1.5 text-left text-sm text-text hover:bg-surface-raised focus:bg-surface-raised focus:outline-none"
            >
              {tag.name}
            </button>

            <p
              :if={@suggestions == [] and is_nil(@create_name)}
              class="px-3 py-1.5 text-xs text-text-muted"
            >
              No matches.
            </p>

            <button
              :if={@create_name}
              type="button"
              phx-click="create_and_assign_tag"
              phx-value-name={@create_name}
              phx-target={@target}
              class={[
                "flex w-full items-center gap-1.5 px-3 py-1.5 text-left text-sm text-primary hover:bg-surface-raised focus:bg-surface-raised focus:outline-none",
                if(@suggestions != [], do: "border-t border-border mt-1 pt-2")
              ]}
            >
              <.icon name="hero-plus" class="size-3.5 shrink-0" /> Create "{@create_name}"
            </button>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp show_dropdown?(open, filter_value) do
    open == true or String.trim(filter_value || "") != ""
  end
end
