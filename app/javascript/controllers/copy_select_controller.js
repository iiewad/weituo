import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="copy-select"
// 班级管理复制视图：勾选达标班级 →「批量复制」modal 选学员范围 → 预览/执行结果在本页右侧 drawer（turbo-frame）内完成。
export default class extends Controller {
  static targets = [ "rowCheckbox", "selectAll", "count", "modal", "drawerToggle", "previewFrame" ]
  static values = { unit: { type: String, default: "个班" } }

  connect() {
    this.refresh()
  }

  toggleAll() {
    const checked = this.selectAllTarget.checked
    this.selectableCheckboxes().forEach((checkbox) => { checkbox.checked = checked })
    this.refresh()
  }

  openModal() {
    this.modalTarget.showModal()
  }

  closeModal() {
    this.modalTarget.close()
  }

  // 表单提交目标是 drawer 的 frame，提交即视为进入预览，关掉 modal 让 drawer 可见
  onSubmit() {
    if (this.hasModalTarget && this.modalTarget.open) this.modalTarget.close()
  }

  onFrameLoad() {
    if (this.hasDrawerToggleTarget) this.drawerToggleTarget.checked = true
  }

  closeDrawer() {
    if (this.hasDrawerToggleTarget) this.drawerToggleTarget.checked = false
    if (this.hasPreviewFrameTarget) this.previewFrameTarget.innerHTML = ""
  }

  refresh() {
    const selected = this.selected()
    if (this.hasCountTarget) {
      this.countTarget.textContent = selected.length > 0 ? `已选 ${selected.length} ${this.unitValue}` : ""
    }
    if (this.hasSelectAllTarget) {
      const selectable = this.selectableCheckboxes()
      this.selectAllTarget.checked = selectable.length > 0 && selectable.every((checkbox) => checkbox.checked)
      this.selectAllTarget.indeterminate = selected.length > 0 && !this.selectAllTarget.checked
    }
  }

  selected() {
    return this.rowCheckboxTargets.filter((checkbox) => checkbox.checked)
  }

  selectableCheckboxes() {
    return this.rowCheckboxTargets.filter((checkbox) => !checkbox.disabled)
  }
}
