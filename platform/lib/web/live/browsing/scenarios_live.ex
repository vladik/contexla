defmodule Contexla.Platform.Web.Browsing.ScenariosLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.{Applications, Browsing}
  alias Contexla.Platform.Browsing.Scenarios.Browser, as: BrowserScenario
  alias Contexla.Platform.Web.Browsing.BrowsingComponents

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:editing, nil)
     |> assign(:form, nil)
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
              |> assign(:form, to_form(BrowserScenario.changeset(scenario, %{})))

            {:error, _} ->
              push_navigate(socket, to: "/browsing/scenarios")
          end
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("validate", %{"browser" => attrs} = params, socket) do
    attrs = Map.put(attrs, "authorized_instance_ids", Map.get(params, "authorized_instance_ids", []))
    cs = BrowserScenario.changeset(socket.assigns.editing, attrs)
    {:noreply, assign(socket, :form, to_form(%{cs | action: :validate}))}
  end

  def handle_event("save", %{"browser" => attrs} = params, socket) do
    attrs = Map.put(attrs, "authorized_instance_ids", Map.get(params, "authorized_instance_ids", []))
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

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_user_context={@current_user_context} current_path={@current_path} instances={@navigation_instances}>
      <.surface flash={assigns[:flash]}>
        <:header>
          <.header id="scenarios-header" icon="hero-play">
            Browser Scenarios
            <:subtitle>Versioned, reusable sequences of browser actions</:subtitle>
            <:actions>
              <UIButton.button :if={@live_action == :index} variant="primary" size="sm" navigate="/browsing/scenarios/new">
                <.icon name="hero-plus" class="size-4" /> New scenario
              </UIButton.button>
              <UIButton.button :if={@live_action != :index} variant="ghost" size="sm" navigate="/browsing/scenarios">
                <.icon name="hero-arrow-left" class="size-4" /> All scenarios
              </UIButton.button>
            </:actions>
          </.header>
        </:header>

        <BrowsingComponents.browsing_nav current_path={@current_path} />

        <div :if={@live_action == :index}>
          <div :if={@scenarios == []} class="rounded-lg border border-border bg-surface p-8 text-center text-sm text-text-muted">
            No browser scenarios yet. Create one to define reusable browser action sequences.
          </div>

          <div :if={@scenarios != []} class="divide-y divide-border rounded-lg border border-border">
            <div :for={scenario <- @scenarios} class="flex items-center justify-between gap-3 px-4 py-3">
              <div class="min-w-0">
                <div class="flex items-center gap-2">
                  <span class="font-medium text-text">{scenario.name}</span>
                  <span class="rounded bg-surface-raised px-1.5 py-0.5 text-xs text-text-muted">v{scenario.version}</span>
                  <span class={["rounded px-1.5 py-0.5 text-xs",
                    if(scenario.access_mode == :shared,
                      do: "bg-green-50 text-green-700",
                      else: "bg-surface-raised text-text-muted")]}>
                    {scenario.access_mode}
                  </span>
                </div>
                <div class="mt-0.5 text-xs text-text-muted">
                  {length(scenario.steps)} step{if length(scenario.steps) != 1, do: "s"}
                  {if scenario.description, do: " · #{scenario.description}"}
                </div>
              </div>
              <div class="flex shrink-0 items-center gap-2">
                <UIButton.button variant="ghost" size="xs" navigate={"/browsing/scenarios/#{scenario.id}/edit"}>
                  Edit
                </UIButton.button>
                <UIButton.button variant="ghost" size="xs" phx-click="delete" phx-value-id={scenario.id} data-confirm="Delete this scenario?">
                  Delete
                </UIButton.button>
              </div>
            </div>
          </div>
        </div>

        <div :if={@live_action in [:new, :edit]} class="max-w-lg">
          <.form for={@form} phx-change="validate" phx-submit="save" class="space-y-4">
            <div>
              <label class="mb-1 block text-xs font-medium text-text-muted">Name</label>
              <.input field={@form[:name]} placeholder="e.g. Standard login flow" />
            </div>
            <div>
              <label class="mb-1 block text-xs font-medium text-text-muted">Description</label>
              <.input field={@form[:description]} placeholder="Briefly describe what this scenario does" />
            </div>
            <BrowsingComponents.access_control form={@form} instances={@instances} />
            <div class="flex gap-2">
              <UIButton.button type="submit" variant="primary" size="sm">Save scenario</UIButton.button>
              <UIButton.button type="button" variant="ghost" size="sm" navigate="/browsing/scenarios">Cancel</UIButton.button>
            </div>
          </.form>
        </div>
      </.surface>
    </Layouts.app>
    """
  end

  defp load_scenarios(socket) do
    assign(socket, :scenarios, Browsing.list_browser_scenarios())
  end
end
