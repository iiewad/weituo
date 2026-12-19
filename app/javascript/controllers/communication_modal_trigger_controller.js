import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="communication-modal-trigger"
// 沟通区块里的「登记沟通」入口：把表单地址交给页面上的登记沟通弹窗。
export default class extends Controller {
  static values = { url: String }

  open() {
    document.dispatchEvent(new CustomEvent("communication-modal:open", {
      detail: { url: this.urlValue }
    }))
  }
}
