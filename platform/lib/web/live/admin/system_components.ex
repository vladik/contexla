defmodule Contexla.Platform.Web.Admin.SystemComponents do
  use Contexla.Platform.Web, :html

  @tabs [
    %{label: "Overview", tab: "overview", href: "/operations"},
    %{label: "Runtime", tab: "runtime", href: "/operations?tab=runtime"},
    %{label: "Jobs", tab: "jobs", href: "/admin/jobs"},
    %{label: "Audit", tab: "audit", href: "/operations?tab=audit"}
  ]

  attr :active_tab, :string, required: true

  def system_nav(assigns) do
    assigns = assign(assigns, :tabs, @tabs)

    ~H"""
    <div class="mb-6 flex gap-1 border-b border-border">
      <a
        :for={tab <- @tabs}
        href={tab.href}
        class={[
          "px-3 py-2 text-sm font-medium transition-colors",
          if(@active_tab == tab.tab,
            do: "border-b-2 border-primary text-text -mb-px",
            else: "text-text-muted hover:text-text"
          )
        ]}
      >
        {tab.label}
      </a>
    </div>
    """
  end
end
