import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="communication-modal"
// 登记沟通弹窗：由沟通区块的「登记沟通」按钮按需加载表单，保存成功后关闭并刷新沟通区块。
export default class extends Controller {
  static targets = [ "frame" ]

  connect() {
    this.handleOpen = (event) => this.open(event.detail.url)
    document.addEventListener("communication-modal:open", this.handleOpen)
  }

  disconnect() {
    document.removeEventListener("communication-modal:open", this.handleOpen)
  }

  open(url) {
    const frame = this.frameTarget
    frame.innerHTML = '<p class="py-8 text-center text-xs text-base-content/50">加载中…</p>'
    if (frame.getAttribute("src") === url) {
      frame.reload()
    } else {
      frame.src = url
    }
    if (!this.element.open) this.element.showModal()
  }

  close() {
    this.element.close()
  }

  onSubmitEnd(event) {
    if (event.detail.success) this.close()
  }
}
