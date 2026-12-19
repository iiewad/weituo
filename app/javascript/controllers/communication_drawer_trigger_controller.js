import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="communication-drawer-trigger"
// 页面内「登记沟通」入口：把沟通工作台地址交给共享超大抽屉打开，不整页跳转。
export default class extends Controller {
  static values = { url: String }

  open(event) {
    event.preventDefault()
    document.dispatchEvent(new CustomEvent("communication-drawer:open", {
      detail: { url: this.urlValue }
    }))
  }
}
