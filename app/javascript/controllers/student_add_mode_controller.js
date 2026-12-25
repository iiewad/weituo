import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="student-add-mode"
// 班级学员录入方式：勾选已有学员 / 从预留表选学员 / 粘贴名单。
export default class extends Controller {
  static targets = [ "picked", "reservations", "text" ]

  connect() {
    this.apply()
  }

  apply() {
    const mode = this.element.querySelector("input[type='radio']:checked")?.value || "pick"
    this.togglePane(this.pickedTarget, mode === "pick")
    if (this.hasReservationsTarget) this.togglePane(this.reservationsTarget, mode === "reservations")
    this.togglePane(this.textTarget, mode === "text")
  }

  togglePane(pane, active) {
    pane.classList.toggle("hidden", !active)
    // 只提交当前方式的内容：禁用非当前面板的勾选与文本框，避免多路输入同时提交
    pane.querySelectorAll("input[type='checkbox'], textarea").forEach((field) => {
      field.disabled = !active
    })
  }
}
