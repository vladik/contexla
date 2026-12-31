// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//
// If you have dependencies that try to import CSS, esbuild will generate a separate `app.css` file.
// To load it, simply add a second `<link>` to your `root.html.heex` file.

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import {hooks as colocatedHooks} from "phoenix-colocated/contexla"

const systemTheme = () => matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light"

const setTheme = theme => {
  const selected = theme === "system" ? systemTheme() : theme
  document.documentElement.classList.toggle("dark", selected === "dark")
  document.documentElement.dataset.themeSource = theme === "system" ? "system" : "user"

  if (theme === "system") {
    localStorage.removeItem("phx:theme")
  } else {
    localStorage.setItem("phx:theme", theme)
  }

  document.querySelectorAll("[data-theme-choice]").forEach(button => {
    button.setAttribute("aria-pressed", String(button.dataset.themeChoice === selected))
  })
}

setTheme(localStorage.getItem("phx:theme") || "system")
window.addEventListener("storage", event => event.key === "phx:theme" && setTheme(event.newValue || "system"))
window.addEventListener("phx:set-theme", event => setTheme(event.target.dataset.phxTheme))
document.addEventListener("click", event => {
  const choice = event.target.closest("[data-theme-choice]")
  if (choice) {
    setTheme(choice.dataset.themeChoice)
    choice.closest("[data-theme-menu]")?.removeAttribute("open")
  }
})
matchMedia("(prefers-color-scheme: dark)").addEventListener("change", () => {
  if (document.documentElement.dataset.themeSource === "system") setTheme("system")
})

const installGlobalTooltips = () => {
  const tooltip = document.createElement("div")
  tooltip.id = "app-global-tooltip"
  tooltip.className = "app-global-tooltip"
  tooltip.setAttribute("role", "tooltip")
  tooltip.hidden = true
  document.body.appendChild(tooltip)
  let activeTrigger = null

  const hide = () => {
    activeTrigger?.removeAttribute("aria-describedby")
    activeTrigger = null
    tooltip.hidden = true
  }

  const show = trigger => {
    const text = trigger?.dataset.tooltip
    if (!text) return
    activeTrigger = trigger
    tooltip.textContent = text
    tooltip.hidden = false
    trigger.setAttribute("aria-describedby", tooltip.id)
    const triggerRect = trigger.getBoundingClientRect()
    const tooltipRect = tooltip.getBoundingClientRect()
    const gap = 8
    const edge = 8
    let left = triggerRect.left + (triggerRect.width - tooltipRect.width) / 2
    let top = triggerRect.top - tooltipRect.height - gap

    if (trigger.dataset.tooltipPosition === "side") {
      const sidebarRect = trigger.closest(".shell-sidebar")?.getBoundingClientRect() || triggerRect
      left = sidebarRect.right + gap
      top = triggerRect.top + (triggerRect.height - tooltipRect.height) / 2
    }

    tooltip.style.left = `${Math.min(Math.max(left, edge), window.innerWidth - tooltipRect.width - edge)}px`
    tooltip.style.top = `${Math.min(Math.max(top, edge), window.innerHeight - tooltipRect.height - edge)}px`
  }

  document.addEventListener("pointerover", event => {
    const trigger = event.target instanceof Element ? event.target.closest("[data-tooltip]") : null
    if (trigger && !trigger.contains(event.relatedTarget)) show(trigger)
  })
  document.addEventListener("pointerout", event => {
    if (activeTrigger && !activeTrigger.contains(event.relatedTarget)) hide()
  })
  document.addEventListener("focusin", event => {
    const trigger = event.target instanceof Element ? event.target.closest("[data-tooltip]") : null
    if (trigger) show(trigger)
  })
  document.addEventListener("focusout", hide)
  document.addEventListener("keydown", event => event.key === "Escape" && hide())
  document.addEventListener("scroll", hide, true)
  window.addEventListener("resize", hide)
}

const installSidebarCollapse = () => {
  const sidebar = document.querySelector("[data-sidebar-root]")
  const trigger = sidebar?.querySelector("[data-sidebar-collapse]")
  if (!sidebar || !trigger) return

  let collapsed = localStorage.getItem("sidebar-collapsed") === "true"
  const render = () => {
    document.documentElement.classList.toggle("sidebar-collapsed", collapsed)
    sidebar.classList.toggle("is-collapsed", collapsed)
    trigger.setAttribute("aria-expanded", String(!collapsed))
    const label = collapsed ? "Expand navigation" : "Collapse navigation"
    trigger.setAttribute("aria-label", label)
    trigger.dataset.tooltip = label
  }

  trigger.addEventListener("click", () => {
    collapsed = !collapsed
    localStorage.setItem("sidebar-collapsed", String(collapsed))
    render()
  })
  render()
}

const installMobileSidebar = () => {
  const sidebar = document.querySelector("[data-sidebar-root]")
  const backdrop = document.querySelector("#app-sidebar-backdrop")
  const trigger = document.querySelector("[data-mobile-sidebar-open]")
  const closeTriggers = document.querySelectorAll("[data-mobile-sidebar-close]")
  if (!sidebar || !backdrop || !trigger) return

  const close = () => {
    sidebar.classList.remove("is-mobile-open")
    backdrop.classList.add("hidden")
    trigger.setAttribute("aria-expanded", "false")
    document.documentElement.classList.remove("overflow-hidden")
  }

  const open = () => {
    sidebar.classList.add("is-mobile-open")
    backdrop.classList.remove("hidden")
    trigger.setAttribute("aria-expanded", "true")
    document.documentElement.classList.add("overflow-hidden")
  }

  trigger.addEventListener("click", open)
  closeTriggers.forEach(closeTrigger => closeTrigger.addEventListener("click", close))
  sidebar.addEventListener("click", event => {
    if (event.target.closest("a[href]")) close()
  })
  document.addEventListener("keydown", event => event.key === "Escape" && close())
}

const installIconPickers = () => {
  document.addEventListener("change", event => {
    const picker = event.target.closest?.("[data-icon-picker]")
    if (picker && event.target.matches("input[type='radio']")) picker.removeAttribute("open")
  })

  document.addEventListener("click", event => {
    document.querySelectorAll("[data-icon-picker][open]").forEach(picker => {
      if (!picker.contains(event.target)) picker.removeAttribute("open")
    })
  })
}

const installSidebarFlyouts = () => {
  const closeAll = () => {
    document.querySelectorAll("[data-sidebar-flyout]").forEach(panel => {
      panel.classList.add("hidden")
      panel.setAttribute("aria-hidden", "true")
      panel.inert = true
    })
    document.querySelectorAll("[data-sidebar-flyout-toggle]").forEach(t => {
      t.setAttribute("aria-expanded", "false")
    })
  }

  const openFlyout = flyoutId => {
    closeAll()
    const panel = document.querySelector(`[data-sidebar-flyout="${flyoutId}"]`)
    const sidebar = document.querySelector("[data-sidebar-root]")
    if (!panel || !sidebar) return

    const sidebarRect = sidebar.getBoundingClientRect()
    panel.style.left = `${sidebarRect.right}px`
    panel.classList.remove("hidden")
    panel.setAttribute("aria-hidden", "false")
    panel.inert = false

    document.querySelector(`[data-sidebar-flyout-toggle="${flyoutId}"]`)
      ?.setAttribute("aria-expanded", "true")

    panel.querySelector("a[href], button:not([data-sidebar-flyout-close])")?.focus()
  }

  document.addEventListener("click", event => {
    const toggle = event.target.closest("[data-sidebar-flyout-toggle]")
    if (toggle) {
      const flyoutId = toggle.dataset.sidebarFlyoutToggle
      const panel = document.querySelector(`[data-sidebar-flyout="${flyoutId}"]`)
      const isOpen = !panel?.classList.contains("hidden")
      if (isOpen) closeAll()
      else openFlyout(flyoutId)
      return
    }
    if (event.target.closest("[data-sidebar-flyout-close]")) closeAll()
  })

  document.addEventListener("keydown", event => {
    if (event.key === "Escape") closeAll()
  })

  window.addEventListener("phx:page-loading-start", ({detail}) => {
    if (detail?.to) closeAll()
  })

  closeAll()
}

const installAgentWorkspace = () => {
  let open = false
  let returnFocus = null

  const workspace = () => document.querySelector("[data-agent-workspace]")
  const backdrop = () => document.querySelector("#agent-workspace-backdrop")
  const toggles = () => document.querySelectorAll("[data-agent-workspace-toggle]")

  const render = () => {
    const ws = workspace()
    document.documentElement.classList.toggle("agent-workspace-open", open)
    if (ws) {
      ws.setAttribute("aria-hidden", String(!open))
      ws.inert = !open
    }
    toggles().forEach(t => t.setAttribute("aria-expanded", String(open)))
    backdrop()?.classList.toggle("hidden", !open)
  }

  const setOpen = (nextOpen, trigger = null) => {
    open = nextOpen
    if (open) returnFocus = trigger || document.activeElement
    render()
    const ws = workspace()
    if (open && ws) {
      ws.querySelector("[data-agent-workspace-close]")?.focus()
    } else if (!open && returnFocus instanceof HTMLElement) {
      returnFocus.focus()
      returnFocus = null
    }
  }

  // Event delegation — works even when the aside isn't in the DOM yet
  document.addEventListener("click", event => {
    if (event.target.closest("[data-agent-workspace-toggle]")) setOpen(!open, event.target.closest("[data-agent-workspace-toggle]"))
    else if (event.target.closest("[data-agent-workspace-close]")) setOpen(false)
  })

  document.addEventListener("keydown", event => {
    if (event.key === "Escape" && open) setOpen(false)
  })

  // Close on any LiveView navigation (detail.to distinguishes navigation from form submits)
  window.addEventListener("phx:page-loading-start", ({detail}) => {
    if (detail?.to) setOpen(false)
  })

  // Re-sync aria/inert after LiveView renders or patches the aside into the DOM
  window.addEventListener("phx:page-loading-stop", render)

  render()
}

window.addEventListener("phx:close_modal", ({detail: {id}}) => {
  const el = document.getElementById(id)
  if (el) el.style.display = ""
})

const installFavoritesSearch = () => {
  document.addEventListener("input", event => {
    const input = event.target.closest("[data-favorites-search]")
    if (!input) return
    const q = input.value.toLowerCase()
    document.querySelectorAll("[data-favorite-name]").forEach(row => {
      const name = row.dataset.favoriteName.toLowerCase()
      row.classList.toggle("hidden", q !== "" && !name.includes(q))
    })
  })
}

installGlobalTooltips()
installSidebarCollapse()
installMobileSidebar()
installIconPickers()
installSidebarFlyouts()
installFavoritesSearch()
installAgentWorkspace()

const Hooks = {
  ScrollBottom: {
    mounted() {
      this.scrollToBottom()
      this.handleEvent("scroll_bottom", () => this.scrollToBottom())
    },
    updated() {
      this.scrollToBottom()
    },
    scrollToBottom() {
      this.el.scrollTop = this.el.scrollHeight
    },
  },
  CtrlEnterSubmit: {
    mounted() {
      this.el.addEventListener("keydown", e => {
        if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) {
          e.preventDefault()
          this.el.closest("form")?.requestSubmit()
        }
      })
    },
  },
  PanelScrollBottom: {
    mounted() {
      this.scrollToBottom()
      this.handleEvent("panel_scroll_bottom", () => this.scrollToBottom())
    },
    updated() {
      this.scrollToBottom()
    },
    scrollToBottom() {
      this.el.scrollTop = this.el.scrollHeight
    },
  },
  PanelCtrlEnter: {
    mounted() {
      this.el.addEventListener("keydown", e => {
        if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) {
          e.preventDefault()
          this.el.closest("form")?.requestSubmit()
        }
      })
    },
  },
  OAuthPopup: {
    mounted() {
      this.handleEvent("open_oauth_window", ({url}) => {
        const w = 600, h = 700
        const left = window.screenX + (window.outerWidth - w) / 2
        const top = window.screenY + (window.outerHeight - h) / 2
        window.open(url, "oauth_popup", `width=${w},height=${h},left=${left},top=${top},toolbar=no,menubar=no`)
      })
    },
  },
  ToastDismiss: {
    mounted() {
      const key = this.el.dataset.flashKey
      this.timeout = setTimeout(() => {
        this.pushEvent("clear-flash", key ? {key} : {})
      }, 5000)
    },
    destroyed() {
      clearTimeout(this.timeout)
    },
  },
}

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 10000,
  params: {_csrf_token: csrfToken},
  hooks: {...Hooks, ...colocatedHooks},
})

window.addEventListener("phx:page-loading-start", () => document.documentElement.classList.add("page-loading"))
window.addEventListener("phx:page-loading-stop", () => document.documentElement.classList.remove("page-loading"))

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

// The lines below enable quality of life phoenix_live_reload
// development features:
//
//     1. stream server logs to the browser console
//     2. click on elements to jump to their definitions in your code editor
//
if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({detail: reloader}) => {
    // Enable server log streaming to client.
    // Disable with reloader.disableServerLogs()
    reloader.enableServerLogs()

    // Open configured PLUG_EDITOR at file:line of the clicked element's HEEx component
    //
    //   * click with "c" key pressed to open at caller location
    //   * click with "d" key pressed to open at function component definition location
    let keyDown
    window.addEventListener("keydown", e => keyDown = e.key)
    window.addEventListener("keyup", _e => keyDown = null)
    window.addEventListener("click", e => {
      if(keyDown === "c"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtCaller(e.target)
      } else if(keyDown === "d"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtDef(e.target)
      }
    }, true)

    window.liveReloader = reloader
  })
}
