import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="student-batch"
// 学员列表勾选后批量删除：工具栏按钮在有选中行后可点，弹窗列出所选学员并提交。
export default class extends Controller {
  static targets = [
    "rowCheckbox", "selectAll", "count", "deleteButton", "deleteModal", "deleteList", "deleteSubmit"
  ]

  connect() {
    this.refresh()
  }

  toggleAll() {
    const checked = this.selectAllTarget.checked
    this.selectableCheckboxes().forEach((checkbox) => { checkbox.checked = checked })
    this.refresh()
  }

  refresh() {
    const selected = this.selected()

    if (this.hasCountTarget) {
      this.countTarget.textContent = selected.length > 0 ? `已选 ${selected.length} 人` : ""
    }
    if (this.hasDeleteButtonTarget) {
      this.deleteButtonTarget.disabled = selected.length === 0
    }
    if (this.hasSelectAllTarget) {
      const selectable = this.selectableCheckboxes()
      this.selectAllTarget.checked = selectable.length > 0 && selectable.every((checkbox) => checkbox.checked)
      this.selectAllTarget.indeterminate = selected.length > 0 && !this.selectAllTarget.checked
    }
  }

  openDelete() {
    const selected = this.selected()
    if (selected.length === 0) return

    this.deleteListTarget.replaceChildren()
    selected.forEach((checkbox) => {
      const input = document.createElement("input")
      input.type = "hidden"
      input.name = "ids[]"
      input.value = checkbox.value

      const badge = document.createElement("span")
      badge.className = "badge badge-ghost badge-sm"
      badge.textContent = checkbox.dataset.studentName
      this.deleteListTarget.append(input, badge)
    })

    if (this.hasDeleteSubmitTarget) this.deleteSubmitTarget.disabled = false
    this.deleteModalTarget.showModal()
  }

  selected() {
    return this.rowCheckboxTargets.filter((checkbox) => checkbox.checked)
  }

  // 已删除学员不可再批量删除，不计入全选范围
  selectableCheckboxes() {
    return this.rowCheckboxTargets.filter((checkbox) => !checkbox.disabled)
  }
}
