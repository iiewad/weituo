import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="overview-duplicates"
// 总览视图重复学员高亮开关；默认开启，关闭后移除名单高亮与重复标记。
export default class extends Controller {
  static targets = [ "toggle" ]

  connect() {
    this.apply()
  }

  toggle() {
    this.apply()
  }

  apply() {
    const enabled = this.hasToggleTarget ? this.toggleTarget.checked : true
    this.element.dataset.overviewHighlight = enabled ? "on" : "off"
  }
}
