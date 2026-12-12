import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="filter-form"
// 学员筛选栏：复选框/搜索框变化后自动提交、× 清除所在 filter 组、重名检查切换。
export default class extends Controller {
  static targets = ["duplicate"]

  connect() {
    this.timeout = null
  }

  disconnect() {
    clearTimeout(this.timeout)
  }

  submit() {
    clearTimeout(this.timeout)
    this.element.requestSubmit()
  }

  // 输入停顿后自动提交（姓名搜索不再需要「查询」按钮）；中文输入法组词中不提交
  debounceSubmit(event) {
    if (event.isComposing) return

    clearTimeout(this.timeout)
    this.timeout = setTimeout(() => this.element.requestSubmit(), 500)
  }

  // 搜索框原生的清除 × 会触发 search 事件，此时值为空，自动提交
  submitIfEmpty(event) {
    if (event.target.value === "") this.element.requestSubmit()
  }

  // 同一 filter 组内单选：勾选某项时清除同组其它项（如沟通预警的「全部 / 1-5 档」）
  selectExclusive(event) {
    const checkbox = event.target
    if (checkbox.checked) {
      checkbox.closest(".filter").querySelectorAll('input[type="checkbox"]').forEach((input) => {
        if (input !== checkbox) input.checked = false
      })
    }
    this.element.requestSubmit()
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
