import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="filter-form"
// 学员筛选栏：复选框/搜索框变化后自动提交、× 清除所在 filter 组、重名检查切换。
export default class extends Controller {
  static targets = ["duplicate"]

  submit() {
    this.element.requestSubmit()
  }

  // 搜索框原生的清除 × 会触发 search 事件，此时值为空，自动提交
  submitIfEmpty(event) {
    if (event.target.value === "") this.element.requestSubmit()
  }

  clearGroup(event) {
    event.currentTarget.closest(".filter").querySelectorAll('input[type="checkbox"]').forEach((input) => {
      input.checked = false
    })
    this.element.requestSubmit()
  }

  toggleDuplicate() {
    this.duplicateTarget.value = this.duplicateTarget.value === "1" ? "" : "1"
    this.element.requestSubmit()
  }
}
