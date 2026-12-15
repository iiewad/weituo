import { Controller } from "@hotwired/stimulus"

// 批量编辑表格单格表单：选择 / 失焦触发 change 后立即提交，由 turbo_stream 回显
export default class extends Controller {
  submit(event) {
    if (event.target.closest("form") === this.element) {
      this.element.requestSubmit()
    }
  }
}
