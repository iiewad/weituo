import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="communication-drawer"
// 超大沟通登记抽屉：由页面内任意「登记沟通」入口按需加载工作台，关闭后保留原页面与抽屉状态。
export default class extends Controller {
  static targets = [ "toggle", "frame" ]

  connect() {
    this.handleOpen = (event) => this.open(event.detail.url)
    this.handleFrameLoad = () => this.scrollToFocus()
    document.addEventListener("communication-drawer:open", this.handleOpen)
    this.frameTarget.addEventListener("turbo:frame-load", this.handleFrameLoad)
  }

  disconnect() {
    document.removeEventListener("communication-drawer:open", this.handleOpen)
    this.frameTarget.removeEventListener("turbo:frame-load", this.handleFrameLoad)
  }

  open(url) {
    if (!url) return
    const frame = this.frameTarget
    frame.innerHTML = '<p class="py-16 text-center text-xs text-base-content/50">加载中…</p>'
    if (frame.getAttribute("src") === url) {
      frame.reload()
    } else {
      frame.src = url
    }
    this.toggleTarget.checked = true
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
