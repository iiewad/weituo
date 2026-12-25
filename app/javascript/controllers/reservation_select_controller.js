import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="reservation-select"
// 预留表勾选学员后，工具栏「批量进班」把勾选学员带入表单，按分组生成新班级或加入已有班级；
// 单组用弹窗，多组用右侧抽屉；超级管理员还可「批量删除」勾选的预留记录（含已进班）。
export default class extends Controller {
  static targets = [
    "rowCheckbox", "selectAll", "groupSelectAll", "count", "batchButton", "deleteButton", "batchModal",
    "batchDrawerToggle", "batchModalSlot", "batchDrawerSlot", "batchContent",
    "idList", "modalCount", "groupRow", "groupCount", "groupNames", "generatePane", "joinPane", "generateEmpty",
    "deleteModal", "deleteList", "deleteSubmit"
  ]

  connect() {
    this.refresh()
  }

  refresh() {
    const selected = this.selected()
    const batchable = this.batchable()

    if (this.hasCountTarget) {
      this.countTarget.textContent = selected.length > 0 ? `已选 ${selected.length} 人` : ""
    }
    if (this.hasBatchButtonTarget) {
      this.batchButtonTarget.disabled = batchable.length === 0
    }
    if (this.hasDeleteButtonTarget) {
      this.deleteButtonTarget.disabled = selected.length === 0
    }
    if (this.hasSelectAllTarget) {
      this.selectAllTarget.checked = this.rowCheckboxTargets.length > 0 &&
        this.rowCheckboxTargets.every((checkbox) => checkbox.checked)
    }
    this.syncGroupCheckboxes()
  }

  // 分组表头的勾选框反映本组状态：全选用 checked，部分选中用 indeterminate（待分班与已进班都适用）
  syncGroupCheckboxes() {
    this.groupSelectAllTargets.forEach((groupCheckbox) => {
      const rows = this.rowCheckboxTargets.filter((checkbox) => checkbox.dataset.groupKey === groupCheckbox.dataset.groupKey)
      const checked = rows.filter((checkbox) => checkbox.checked).length
      groupCheckbox.checked = rows.length > 0 && checked === rows.length
      groupCheckbox.indeterminate = checked > 0 && checked < rows.length
    })
  }

  toggleAll() {
    const checked = this.selectAllTarget.checked
    this.rowCheckboxTargets.forEach((checkbox) => { checkbox.checked = checked })
    this.refresh()
  }

  // 分组表头全选只作用于本组待分班的行
  toggleGroup(event) {
    const groupKey = event.target.dataset.groupKey
    this.rowCheckboxTargets
      .filter((checkbox) => checkbox.dataset.groupKey === groupKey)
      .forEach((checkbox) => { checkbox.checked = event.target.checked })
    this.refresh()
  }

  openBatch() {
    if (!this.hasBatchModalTarget) return

    const selected = this.batchable()
    if (selected.length === 0) return

    this.idListTarget.replaceChildren()
    selected.forEach((checkbox) => {
      const input = document.createElement("input")
      input.type = "hidden"
      input.name = "reservation_ids[]"
      input.value = checkbox.value
      this.idListTarget.append(input)
    })

    if (this.hasModalCountTarget) this.modalCountTarget.textContent = selected.length

    const counts = new Map()
    const names = new Map()
    selected.forEach((checkbox) => {
      const key = checkbox.dataset.groupKey
      counts.set(key, (counts.get(key) || 0) + 1)
      names.set(key, [ ...(names.get(key) || []), checkbox.dataset.studentName ])
    })

    this.groupRowTargets.forEach((row) => {
      const count = counts.get(row.dataset.batchGroup) || 0
      row.dataset.selectedCount = count
      const label = row.querySelector('[data-reservation-select-target="groupCount"]')
      if (label) label.textContent = count > 0 ? `选中 ${count} 人` : ""
      const namesLabel = row.querySelector('[data-reservation-select-target="groupNames"]')
      const list = names.get(row.dataset.batchGroup) || []
      if (namesLabel) namesLabel.textContent = list.length > 0 ? `学员：${list.join("、")}` : ""
    })

    this.applyMode()

    const groupKeys = new Set(selected.map((checkbox) => checkbox.dataset.groupKey))
    if (groupKeys.size > 1) {
      if (this.hasBatchModalTarget && this.batchModalTarget.open) this.batchModalTarget.close()
      if (this.hasBatchDrawerSlotTarget && this.hasBatchDrawerToggleTarget) {
        this.batchDrawerSlotTarget.append(this.batchContentTarget)
        this.batchDrawerToggleTarget.checked = true
      }
    } else {
      if (this.hasBatchDrawerToggleTarget) this.batchDrawerToggleTarget.checked = false
      if (this.hasBatchModalSlotTarget) {
        this.batchModalSlotTarget.append(this.batchContentTarget)
        this.batchModalTarget.showModal()
      }
    }
  }

  closeBatch() {
    if (this.hasBatchModalTarget && this.batchModalTarget.open) this.batchModalTarget.close()
    if (this.hasBatchDrawerToggleTarget) this.batchDrawerToggleTarget.checked = false
  }

  openModal(event) {
    const modal = document.getElementById(event.currentTarget.dataset.modalId)
    if (modal) modal.showModal()
  }

  closeModal(event) {
    const modal = event.currentTarget.closest("dialog")
    if (modal) modal.close()
  }

  openDelete() {
    if (!this.hasDeleteModalTarget) return

    const selected = this.selected()
    if (selected.length === 0) return

    this.deleteListTarget.replaceChildren()
    selected.forEach((checkbox) => {
      const input = document.createElement("input")
      input.type = "hidden"
      input.name = "reservation_ids[]"
      input.value = checkbox.value

      const badge = document.createElement("span")
      badge.className = "badge badge-ghost badge-sm"
      badge.textContent = checkbox.dataset.studentName
      this.deleteListTarget.append(input, badge)
    })

    if (this.hasDeleteSubmitTarget) this.deleteSubmitTarget.disabled = false
    this.deleteModalTarget.showModal()
  }

  switchMode() {
    this.applyMode()
  }

  applyMode() {
    const generate = this.currentMode() === "generate"

    if (this.hasGeneratePaneTarget) this.generatePaneTarget.classList.toggle("hidden", !generate)
    if (this.hasJoinPaneTarget) this.joinPaneTarget.classList.toggle("hidden", generate)

    let visibleGroups = 0
    this.groupRowTargets.forEach((row) => {
      const active = generate && row.dataset.selectedCount !== "0"
      row.classList.toggle("hidden", !active)
      if (active) visibleGroups += 1
      row.querySelectorAll("select, input").forEach((field) => { field.disabled = !active })
    })

    if (this.hasJoinPaneTarget) {
      this.joinPaneTarget.querySelectorAll("select, input").forEach((el) => { el.disabled = generate })
    }
    if (this.hasGenerateEmptyTarget) {
      this.generateEmptyTarget.classList.toggle("hidden", !(generate && visibleGroups === 0))
    }
  }

  currentMode() {
    const checked = this.element.querySelector("input[name='mode']:checked")
    return checked ? checked.value : "generate"
  }

  selected() {
    return this.rowCheckboxTargets.filter((checkbox) => checkbox.checked)
  }

  // 批量进班只作用于勾选中的待分班预留；已进班的勾选仅用于批量删除
  batchable() {
    return this.selected().filter((checkbox) => checkbox.dataset.batchEnroll === "true")
  }
}