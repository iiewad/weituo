import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="clipboard"
// 导入明细等长列表的快速复制：取 controller 内列表的逐行文本，写入剪贴板并短暂提示。
export default class extends Controller {
  static targets = [ "button" ]

  async copy() {
    const list = this.element.querySelector("ul")
    if (!list) return

    const text = Array.from(list.querySelectorAll("li"))
      .map((item) => item.textContent.trim())
      .filter(Boolean)
      .join("\n")
    if (!text) return

    try {
      await navigator.clipboard.writeText(text)
    } catch {
      this.fallbackCopy(text)
    }

    this.flashCopied()
  }

  // 非安全上下文（或浏览器拒绝权限）时退回 execCommand
  fallbackCopy(text) {
    const textarea = document.createElement("textarea")
    textarea.value = text
    textarea.setAttribute("readonly", "")
    textarea.style.position = "fixed"
    textarea.style.opacity = "0"
    document.body.appendChild(textarea)
    textarea.select()
    document.execCommand("copy")
    textarea.remove()
  }

  flashCopied() {
    if (!this.hasButtonTarget) return

    const button = this.buttonTarget
    if (!button.dataset.originalLabel) button.dataset.originalLabel = button.textContent
    button.textContent = "已复制"
    clearTimeout(this.resetTimer)
    this.resetTimer = setTimeout(() => {
      button.textContent = button.dataset.originalLabel
    }, 2000)
  }

  disconnect() {
    clearTimeout(this.resetTimer)
  }
}
