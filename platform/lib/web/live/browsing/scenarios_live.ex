defmodule Contexla.Platform.Web.Browsing.ScenariosLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.{Applications, Browsing}
  alias Contexla.Platform.Browsing.Scenarios.Browser, as: BrowserScenario
  alias Contexla.Platform.Web.Browsing.BrowsingComponents

  @step_types ~w[navigate wait_for fill click press assert execute_js listen_network wait_for_network]

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:editing, nil)
     |> assign(:form, nil)
     |> assign(:working_steps, [])
     |> assign(:instances, Applications.list_instances_unscoped())
     |> load_scenarios()}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    socket =
      case socket.assigns.live_action do
        :index ->
          socket
          |> assign(:page_title, "Browser Scenarios")
          |> assign(:breadcrumbs, [
            %{label: "Browsing", href: "/browsing/browser-profiles"},
            %{label: "Scenarios", href: nil}
          ])
          |> assign(:editing, nil)
          |> assign(:form, nil)
          |> assign(:working_steps, [])
          |> load_scenarios()

        :new ->
          socket
          |> assign(:page_title, "New Browser Scenario")
          |> assign(:breadcrumbs, [
            %{label: "Browsing", href: "/browsing/browser-profiles"},
            %{label: "Scenarios", href: "/browsing/scenarios"},
            %{label: "New", href: nil}
          ])
          |> assign(:editing, %BrowserScenario{})
          |> assign(:working_steps, [])
          |> assign(:form, to_form(BrowserScenario.changeset(%BrowserScenario{}, %{})))

        :edit ->
          case Browsing.get_browser_scenario(params["id"]) do
            {:ok, scenario} ->
              socket
              |> assign(:page_title, scenario.name)
              |> assign(:breadcrumbs, [
                %{label: "Browsing", href: "/browsing/browser-profiles"},
                %{label: "Scenarios", href: "/browsing/scenarios"},
                %{label: scenario.name, href: nil}
              ])
              |> assign(:editing, scenario)
              |> assign(:working_steps, scenario.steps || [])
              |> assign(:form, to_form(BrowserScenario.changeset(scenario, %{})))

            {:error, _} ->
              push_navigate(socket, to: "/browsing/scenarios")
          end
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("validate", %{"browser" => attrs} = params, socket) do
    attrs =
      Map.put(attrs, "authorized_instance_ids", Map.get(params, "authorized_instance_ids", []))

    cs = BrowserScenario.changeset(socket.assigns.editing, attrs)
    {:noreply, assign(socket, :form, to_form(%{cs | action: :validate}))}
  end

  def handle_event("save", %{"browser" => attrs} = params, socket) do
    attrs =
      attrs
      |> Map.put("authorized_instance_ids", Map.get(params, "authorized_instance_ids", []))
      |> Map.put("steps", socket.assigns.working_steps)

    result =
      case socket.assigns.editing do
        %BrowserScenario{id: nil} -> Browsing.create_browser_scenario(attrs)
        scenario -> Browsing.update_browser_scenario(scenario, attrs)
      end

    case result do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:success, "Browser scenario saved.")
         |> push_navigate(to: "/browsing/scenarios")}

      {:error, cs} ->
        {:noreply, assign(socket, :form, to_form(cs))}
    end
  end

  def handle_event("delete", %{"id" => id}, socket) do
    case Browsing.get_browser_scenario(id) do
      {:ok, scenario} ->
        Browsing.delete_browser_scenario(scenario)

        {:noreply,
         socket
         |> put_flash(:success, "Browser scenario deleted.")
         |> load_scenarios()}

      {:error, _} ->
        {:noreply, socket}
    end
  end

  def handle_event("add_step", _params, socket) do
    new_step = %{
      "type" => "navigate",
      "url" => "",
      "timeout_ms" => nil,
      "screenshot_on_fail" => false
    }

    {:noreply, assign(socket, :working_steps, socket.assigns.working_steps ++ [new_step])}
  end

  def handle_event("remove_step", %{"index" => idx_str}, socket) do
    idx = String.to_integer(idx_str)
    steps = List.delete_at(socket.assigns.working_steps, idx)
    {:noreply, assign(socket, :working_steps, steps)}
  end

  def handle_event("move_step_up", %{"index" => idx_str}, socket) do
    idx = String.to_integer(idx_str)
    steps = socket.assigns.working_steps

    if idx > 0 do
      {a, b} = {Enum.at(steps, idx - 1), Enum.at(steps, idx)}
      steps = steps |> List.replace_at(idx - 1, b) |> List.replace_at(idx, a)
      {:noreply, assign(socket, :working_steps, steps)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("move_step_down", %{"index" => idx_str}, socket) do
    idx = String.to_integer(idx_str)
    steps = socket.assigns.working_steps

    if idx < length(steps) - 1 do
      {a, b} = {Enum.at(steps, idx), Enum.at(steps, idx + 1)}
      steps = steps |> List.replace_at(idx, b) |> List.replace_at(idx + 1, a)
      {:noreply, assign(socket, :working_steps, steps)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("update_step", %{"index" => idx_str} = params, socket) do
    idx = String.to_integer(idx_str)
    step_params = Map.get(params, "step", %{})
    type = Map.get(step_params, "type", "navigate")
    timeout_ms = parse_optional_int(Map.get(step_params, "timeout_ms", ""))
    screenshot_on_fail = Map.get(step_params, "screenshot_on_fail") == "true"

    step =
      %{
        "type" => type,
        "url" => Map.get(step_params, "url", ""),
        "selector" => Map.get(step_params, "selector", ""),
        "value" => Map.get(step_params, "value", ""),
        "key" => Map.get(step_params, "key", ""),
        "script" => Map.get(step_params, "script", ""),
        "condition" => Map.get(step_params, "condition", ""),
        "url_pattern" => Map.get(step_params, "url_pattern", ""),
        "timeout_ms" => timeout_ms,
        "screenshot_on_fail" => screenshot_on_fail
      }
      |> Enum.reject(fn {_k, v} -> v == "" or is_nil(v) end)
      |> Map.new()
      |> Map.put("type", type)

    steps = List.replace_at(socket.assigns.working_steps, idx, step)
    {:noreply, assign(socket, :working_steps, steps)}
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :step_types, @step_types)

    ~H"""
    <Layouts.app
      flash={@flash}
      current_user_context={@current_user_context}
      current_path={@current_path}
      instances={@navigation_instances}
    >
      <.surface flash={assigns[:flash]}>
        <:header>
          <.header id="scenarios-header" icon="hero-play">
            Browser Scenarios
            <:subtitle>Versioned, reusable sequences of browser actions</:subtitle>
            <:actions>
              <UIButton.button
                :if={@live_action == :index}
                variant="primary"
                size="sm"
                navigate="/browsing/scenarios/new"
              >
                <.icon name="hero-plus" class="size-4" /> New scenario
              </UIButton.button>
              <UIButton.button
                :if={@live_action != :index}
                variant="ghost"
                size="sm"
                navigate="/browsing/scenarios"
              >
                <.icon name="hero-arrow-left" class="size-4" /> All scenarios
              </UIButton.button>
            </:actions>
          </.header>
        </:header>

        <BrowsingComponents.browsing_nav current_path={@current_path} />

        <div :if={@live_action == :index}>
          <div
            :if={@scenarios == []}
            class="rounded-lg border border-border bg-surface p-8 text-center text-sm text-text-muted"
          >
            No browser scenarios yet. Create one to define reusable browser action sequences.
          </div>

          <div :if={@scenarios != []} class="divide-y divide-border rounded-lg border border-border">
            <div
              :for={scenario <- @scenarios}
              class="flex items-center justify-between gap-3 px-4 py-3"
            >
              <div class="min-w-0">
                <div class="flex items-center gap-2">
                  <span class="font-medium text-text">{scenario.name}</span>
                  <span class="rounded bg-surface-raised px-1.5 py-0.5 text-xs text-text-muted">v{scenario.version}</span>
                  <span class={[
                    "rounded px-1.5 py-0.5 text-xs",
                    if(scenario.access_mode == :shared,
                      do: "bg-green-50 text-green-700",
                      else: "bg-surface-raised text-text-muted"
                    )
                  ]}>
                    {scenario.access_mode}
                  </span>
                </div>
                <div class="mt-0.5 text-xs text-text-muted">
                  {length(scenario.steps)} step{if length(scenario.steps) != 1, do: "s"}
                  {if scenario.description, do: " · #{scenario.description}"}
                </div>
              </div>
              <div class="flex shrink-0 items-center gap-2">
                <UIButton.button
                  variant="ghost"
                  size="sm"
                  navigate={"/browsing/scenarios/#{scenario.id}/edit"}
                >
                  Edit
                </UIButton.button>
                <UIButton.button
                  variant="ghost"
                  size="sm"
                  phx-click="delete"
                  phx-value-id={scenario.id}
                  data-confirm="Delete this scenario?"
                >
                  Delete
                </UIButton.button>
              </div>
            </div>
          </div>
        </div>

        <div :if={@live_action in [:new, :edit]} class="max-w-2xl space-y-6">
          <.form for={@form} phx-change="validate" phx-submit="save" class="space-y-4">
            <div>
              <label class="mb-1 block text-xs font-medium text-text-muted">Name</label>
              <.input field={@form[:name]} placeholder="e.g. Standard login flow" />
            </div>
            <div>
              <label class="mb-1 block text-xs font-medium text-text-muted">Description</label>
              <.input
                field={@form[:description]}
                placeholder="Briefly describe what this scenario does"
              />
            </div>
            <BrowsingComponents.access_control form={@form} instances={@instances} />
            <div class="flex gap-2">
              <UIButton.button type="submit" variant="primary" size="sm">Save scenario</UIButton.button>
              <UIButton.button type="button" variant="ghost" size="sm" navigate="/browsing/scenarios">Cancel</UIButton.button>
            </div>
          </.form>

          <div>
            <div class="mb-3 flex items-center justify-between">
              <h3 class="text-sm font-medium text-text">
                Steps <span class="ml-1 text-xs text-text-muted">({length(@working_steps)})</span>
              </h3>
              <UIButton.button type="button" variant="ghost" size="sm" phx-click="add_step">
                <.icon name="hero-plus" class="size-3.5" /> Add step
              </UIButton.button>
            </div>

            <div
              :if={@working_steps == []}
              class="rounded-lg border border-dashed border-border p-6 text-center text-sm text-text-muted"
            >
              No steps yet — add steps to define the browser action sequence.
            </div>

            <div class="space-y-2">
              <div
                :for={{step, i} <- Enum.with_index(@working_steps)}
                class="rounded-lg border border-border bg-surface p-3"
              >
                <div class="mb-2 flex items-center justify-between gap-2">
                  <span class="text-xs font-mono text-text-muted">#{i + 1}</span>
                  <div class="flex items-center gap-1">
                    <button
                      type="button"
                      phx-click="move_step_up"
                      phx-value-index={i}
                      class="rounded p-1 text-text-muted hover:text-text disabled:opacity-30"
                      disabled={i == 0}
                    >
                      <.icon name="hero-chevron-up" class="size-3.5" />
                    </button>
                    <button
                      type="button"
                      phx-click="move_step_down"
                      phx-value-index={i}
                      class="rounded p-1 text-text-muted hover:text-text disabled:opacity-30"
                      disabled={i == length(@working_steps) - 1}
                    >
                      <.icon name="hero-chevron-down" class="size-3.5" />
                    </button>
                    <button
                      type="button"
                      phx-click="remove_step"
                      phx-value-index={i}
                      class="rounded p-1 text-text-muted hover:text-red-500"
                    >
                      <.icon name="hero-x-mark" class="size-3.5" />
                    </button>
                  </div>
                </div>

                <form phx-change="update_step" phx-value-index={i} class="space-y-2">
                  <input type="hidden" name="index" value={i} />
                  <div class="flex flex-wrap gap-2">
                    <div class="shrink-0">
                      <label class="mb-0.5 block text-xs text-text-muted">Type</label>
                      <select
                        name="step[type]"
                        class="rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary"
                      >
                        <option
                          :for={t <- @step_types}
                          value={t}
                          selected={Map.get(step, "type") == t}
                        >
                          {t}
                        </option>
                      </select>
                    </div>

                    <div :if={Map.get(step, "type") in ~w[navigate]} class="flex-1 min-w-48">
                      <label class="mb-0.5 block text-xs text-text-muted">URL</label>
                      <input
                        type="text"
                        name="step[url]"
                        value={Map.get(step, "url", "")}
                        placeholder="https://example.com/page"
                        class="w-full rounded border border-border bg-surface px-2 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary"
                      />
                    </div>

                    <div
                      :if={
                        Map.get(step, "type") in ~w[wait_for fill click assert element_visible element_hidden]
                      }
                      class="flex-1 min-w-48"
                    >
                      <label class="mb-0.5 block text-xs text-text-muted">Selector</label>
                      <input
                        type="text"
                        name="step[selector]"
                        value={Map.get(step, "selector", "")}
                        placeholder="#element, .class"
                        class="w-full rounded border border-border bg-surface px-2 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary"
                      />
                    </div>

                    <div :if={Map.get(step, "type") in ~w[fill]} class="flex-1 min-w-32">
                      <label class="mb-0.5 block text-xs text-text-muted">Value</label>
                      <input
                        type="text"
                        name="step[value]"
                        value={Map.get(step, "value", "")}
                        placeholder="text to type"
                        class="w-full rounded border border-border bg-surface px-2 py-1.5 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary"
                      />
                    </div>

                    <div :if={Map.get(step, "type") in ~w[press]} class="flex-1 min-w-32">
                      <label class="mb-0.5 block text-xs text-text-muted">Key</label>
                      <input
                        type="text"
                        name="step[key]"
                        value={Map.get(step, "key", "")}
                        placeholder="Enter, Tab, Escape"
                        class="w-full rounded border border-border bg-surface px-2 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary"
                      />
                    </div>

                    <div :if={Map.get(step, "type") in ~w[execute_js]} class="flex-1 min-w-48">
                      <label class="mb-0.5 block text-xs text-text-muted">Script</label>
                      <input
                        type="text"
                        name="step[script]"
                        value={Map.get(step, "script", "")}
                        placeholder="document.querySelector('#btn').click()"
                        class="w-full rounded border border-border bg-surface px-2 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary"
                      />
                    </div>

                    <div :if={Map.get(step, "type") in ~w[assert]} class="flex-1 min-w-32">
                      <label class="mb-0.5 block text-xs text-text-muted">Condition</label>
                      <input
                        type="text"
                        name="step[condition]"
                        value={Map.get(step, "condition", "")}
                        placeholder="visible, exists, text=…"
                        class="w-full rounded border border-border bg-surface px-2 py-1.5 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary"
                      />
                    </div>

                    <div
                      :if={Map.get(step, "type") in ~w[listen_network wait_for_network]}
                      class="flex-1 min-w-48"
                    >
                      <label class="mb-0.5 block text-xs text-text-muted">URL pattern</label>
                      <input
                        type="text"
                        name="step[url_pattern]"
                        value={Map.get(step, "url_pattern", "")}
                        placeholder="/api/data"
                        class="w-full rounded border border-border bg-surface px-2 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary"
                      />
                    </div>
                  </div>

                  <div class="flex flex-wrap items-center gap-3 pt-1">
                    <div>
                      <label class="mb-0.5 block text-xs text-text-muted">Timeout (ms)</label>
                      <input
                        type="number"
                        name="step[timeout_ms]"
                        value={Map.get(step, "timeout_ms") || ""}
                        placeholder="default"
                        class="w-24 rounded border border-border bg-surface px-2 py-1.5 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary"
                      />
                    </div>
                    <div class="flex items-center gap-1.5 pt-4">
                      <input
                        type="checkbox"
                        name="step[screenshot_on_fail]"
                        value="true"
                        checked={Map.get(step, "screenshot_on_fail") == true}
                        class="rounded border-border text-primary focus:ring-primary"
                      />
                      <label class="text-xs text-text-muted">Screenshot on fail</label>
                    </div>
                  </div>
                </form>
              </div>
            </div>
          </div>
        </div>
      </.surface>
    </Layouts.app>
    """
  end

  defp load_scenarios(socket) do
    assign(socket, :scenarios, Browsing.list_browser_scenarios())
  end

  defp parse_optional_int(""), do: nil
  defp parse_optional_int(nil), do: nil

  defp parse_optional_int(s) when is_binary(s) do
    case Integer.parse(s) do
      {n, ""} -> n
      _ -> nil
    end
  end

  defp parse_optional_int(n) when is_integer(n), do: n
end
