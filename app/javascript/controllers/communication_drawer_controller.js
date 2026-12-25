import { Controller } from "@hotwired/stimulus"

const FOCUSABLE_SELECTOR = [
  "a[href]",
  "button:not([disabled])",
  "textarea:not([disabled])",
  "input:not([disabled]):not([type='hidden'])",
  "select:not([disabled])",
  "[tabindex]:not([tabindex='-1'])"
].join(", ")
const CLOSE_LABEL_SELECTOR = 'label[for="communication-workspace-toggle"]'

// Connects to data-controller="communication-drawer"
// 超大沟通登记抽屉：由页面内任意「登记沟通」入口按需加载工作台，关闭后保留原页面与抽屉状态。
export default class extends Controller {
  static targets = [ "toggle", "frame", "panel", "skeleton" ]

  connect() {
    this.lastTrigger = null
    this.handleOpen = (event) => this.open(event.detail.url)
    this.handleFrameLoad = () => this.frameLoaded()
    this.handleToggleChange = () => {
      if (!this.toggleTarget.checked) this.closed()
    }
    this.handleKeydown = (event) => this.keydown(event)
    this.handleClick = (event) => this.click(event)

    document.addEventListener("communication-drawer:open", this.handleOpen)
    document.addEventListener("keydown", this.handleKeydown)
    this.frameTarget.addEventListener("turbo:frame-load", this.handleFrameLoad)
    this.toggleTarget.addEventListener("change", this.handleToggleChange)
    this.element.addEventListener("click", this.handleClick)
  }

  disconnect() {
    document.removeEventListener("communication-drawer:open", this.handleOpen)
    document.removeEventListener("keydown", this.handleKeydown)
    this.frameTarget.removeEventListener("turbo:frame-load", this.handleFrameLoad)
    this.toggleTarget.removeEventListener("change", this.handleToggleChange)
    this.element.removeEventListener("click", this.handleClick)
  }

  open(url) {
    if (!url) return
    const event = new CustomEvent("communication-drawer:before-open", {
      bubbles: true, cancelable: true, detail: { url }
    })
    document.dispatchEvent(event)
    if (event.defaultPrevented) return

    if (!this.toggleTarget.checked) {
      this.lastTrigger = document.activeElement instanceof HTMLElement ? document.activeElement : null
    }
    const frame = this.frameTarget
    this.showSkeleton()
    frame.setAttribute("aria-busy", "true")
    if (frame.getAttribute("src") === url) {
      frame.reload()
    } else {
      frame.src = url
    }
    this.toggleTarget.checked = true
  }

  requestClose() {
    if (!this.toggleTarget.checked) return
    const event = new CustomEvent("communication-drawer:before-close", { bubbles: true, cancelable: true })
    document.dispatchEvent(event)
    if (event.defaultPrevented) return
    this.close()
  }

  close() {
    this.toggleTarget.checked = false
    this.closed()
  }

  closed() {
    this.frameTarget.removeAttribute("aria-busy")
    const target = this.lastTrigger
    this.lastTrigger = null
    if (target && document.contains(target)) target.focus({ preventScroll: true })
  }

  frameLoaded() {
    this.frameTarget.removeAttribute("aria-busy")
    this.scrollToFocus()
    if (this.toggleTarget.checked && !this.panelTarget.contains(document.activeElement)) {
      this.panelTarget.focus({ preventScroll: true })
    }
  }

  showSkeleton() {
    const frame = this.frameTarget
    if (this.hasSkeletonTarget) {
      frame.replaceChildren(this.skeletonTarget.content.cloneNode(true))
    } else {
      frame.innerHTML = '<p class="py-16 text-center text-xs text-base-content/50">加载中…</p>'
    }
  }

  click(event) {
    const closeControl = event.target.closest(CLOSE_LABEL_SELECTOR) || event.target.closest(".drawer-overlay")
    if (!closeControl || !this.toggleTarget.checked) return
    event.preventDefault()
    this.requestClose()
  }

  keydown(event) {
    if (!this.toggleTarget.checked) return
    if (event.key === "Escape") {
      if (event.defaultPrevented) return
      event.preventDefault()
      this.requestClose()
    } else if (event.key === "Tab") {
      this.trapFocus(event)
    }
  }

  trapFocus(event) {
    const focusables = Array.from(this.panelTarget.querySelectorAll(FOCUSABLE_SELECTOR)).filter((el) => {
      return el.getClientRects().length > 0
    })
    if (focusables.length === 0) {
      event.preventDefault()
      this.panelTarget.focus()
      return
    }
    const first = focusables[0]
    const last = focusables[focusables.length - 1]
    const active = document.activeElement
    const inside = this.panelTarget.contains(active)
    if (event.shiftKey) {
      if (!inside || active === first || active === this.panelTarget) {
        event.preventDefault()
        last.focus()
      }
    } else if (!inside || active === last) {
      event.preventDefault()
      first.focus()
    }
  }

  // 支持 focus=timeline|form 与 #note-:id 定位到对应区块
  scrollToFocus() {
    const frame = this.frameTarget
    const source = frame.getAttribute("src")
    if (!source) return
    let url
    try {
      url = new URL(source, window.location.origin)
    } catch {
      return
    }
    const selectors = []
    if (url.hash) selectors.push(url.hash)
    if (url.searchParams.get("focus") === "timeline") selectors.push("#communication-timeline")
    if (url.searchParams.get("focus") === "form") selectors.push("#communication-form")

    selectors.some((selector) => {
      const target = frame.querySelector(selector)
      if (!target) return false
      requestAnimationFrame(() => target.scrollIntoView({ block: "start" }))
      return true
    })
  }
}
