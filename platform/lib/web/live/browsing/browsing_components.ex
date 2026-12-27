defmodule Contexla.Platform.Web.Browsing.BrowsingComponents do
  use Contexla.Platform.Web, :html

  @sections [
    %{label: "Browser Profiles", path: "/browsing/browser-profiles"},
    %{label: "Identities", path: "/browsing/identities"},
    %{label: "Session Profiles", path: "/browsing/session-profiles"},
    %{label: "Routing Profiles", path: "/browsing/routing-profiles"},
    %{label: "Scenarios", path: "/browsing/scenarios"}
  ]

  attr :current_path, :string, required: true

  def browsing_nav(assigns) do
    assigns = assign(assigns, :sections, @sections)

    ~H"""
    <div class="mb-6 flex gap-1 border-b border-border">
      <a
        :for={section <- @sections}
        href={section.path}
        class={[
          "px-3 py-2 text-sm font-medium transition-colors",
          if(String.starts_with?(@current_path, section.path),
            do: "border-b-2 border-primary text-text -mb-px",
            else: "text-text-muted hover:text-text"
          )
        ]}
      >
        {section.label}
      </a>
    </div>
    """
  end

  # Renders an access_mode select + authorized_instance_ids checkbox list.
  # Authorized instance IDs are submitted as top-level `authorized_instance_ids[]` params,
  # separate from the entity's own form key. Each LiveView's save handler merges them in.
  attr :form, :any, required: true
  attr :instances, :list, required: true
  attr :access_mode_field, :atom, default: :access_mode
  attr :authorized_ids_field, :atom, default: :authorized_instance_ids

  def access_control(assigns) do
    ~H"""
    <div>
      <label class="mb-1 block text-xs font-medium text-text-muted">Access</label>
      <.input
        type="select"
        field={@form[@access_mode_field]}
        options={[
          {"Shared — available to all applications", "shared"},
          {"Restricted — explicit authorization required", "restricted"}
        ]}
      />
    </div>
    <div>
      <label class="mb-2 block text-xs font-medium text-text-muted">Authorized applications</label>
      <p class="mb-2 text-xs text-text-muted">
        Only applies when access is Restricted.
        If none are selected the profile is inaccessible to all applications.
      </p>
      <div class="space-y-1 rounded-lg border border-border p-3">
        <label :for={instance <- @instances} class="flex items-center gap-2 text-sm text-text">
          <input
            type="checkbox"
            name="authorized_instance_ids[]"
            value={instance.id}
            checked={
              instance.id in (Phoenix.HTML.Form.input_value(@form, @authorized_ids_field) || [])
            }
            class="rounded border-border"
          />
          {instance.name}
        </label>
        <p :if={@instances == []} class="text-xs text-text-muted">
          No application instances found.
        </p>
      </div>
    </div>
    """
  end
end
