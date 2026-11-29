import { Controller } from "@hotwired/stimulus"

// 学员编辑页的监护人：从 <template> 追加一组空白监护人字段，由 Student 的
// accepts_nested_attributes_for 一并保存（全空的组会被 reject_if 丢弃）
export default class extends Controller {
  static targets = ["container", "template"]

  add(event) {
    event.preventDefault()
    const content = this.templateTarget.innerHTML.replace(/NEW_RECORD/g, Date.now())
    this.containerTarget.insertAdjacentHTML("beforeend", content)
  }
}
