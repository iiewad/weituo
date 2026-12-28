import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="overview-duplicates"
// 总览视图按用户勾选的班级范围即时计算重复学员；未选班级不参与比对。
export default class extends Controller {
  static targets = [ "card", "selector", "count", "summary", "clearButton" ]

  connect() {
    this.selectorTargets.forEach((selector) => { selector.checked = false })
    this.recompute()
  }

  recompute() {
    const selectedCards = this.cardTargets.filter((card) => this.selectorFor(card)?.checked)
    this.cardTargets.forEach((card) => {
      card.dataset.overviewSelected = this.selectorFor(card)?.checked ? "true" : "false"
      this.resetCard(card)
    })

    const memberships = new Map()
    selectedCards.forEach((card) => {
      card.querySelectorAll("[data-overview-student]").forEach((row) => {
        const studentId = row.dataset.overviewStudent
        if (!studentId) return
        if (!memberships.has(studentId)) {
          memberships.set(studentId, {
            label: row.dataset.overviewStudentLabel || row.textContent.trim(),
            cardRows: new Map()
          })
        }
        memberships.get(studentId).cardRows.set(card.dataset.overviewKlass, { card, row })
      })
    })

    const duplicateStudents = [ ...memberships.values() ].filter((entry) => entry.cardRows.size > 1)
    duplicateStudents.forEach((entry) => {
      const members = [ ...entry.cardRows.values() ]
      const classNames = members.map(({ card }) => card.dataset.overviewKlassName).join("、")
      members.forEach(({ card, row }) => {
        row.classList.add("is-duplicate")
        row.dataset.overviewDuplicate = "true"
        row.title = `${entry.label} · 所选范围内重复：同时在 ${classNames}`
        this.showHighlightToggle(card)
      })
    })

    this.countTarget.textContent = duplicateStudents.length
    this.updateSummary(selectedCards.length, duplicateStudents.length)
    this.clearButtonTarget.classList.toggle("hidden", selectedCards.length === 0)
  }

  clearSelection() {
    this.selectorTargets.forEach((selector) => { selector.checked = false })
    this.recompute()
  }

  toggleHighlight(event) {
    const card = event.currentTarget.closest("[data-overview-duplicates-target='card']")
    if (!card) return
    card.dataset.overviewHighlight = event.currentTarget.checked ? "on" : "off"
  }

  selectorFor(card) {
    return card.querySelector("[data-overview-duplicates-target='selector']")
  }

  resetCard(card) {
    card.dataset.overviewHighlight = "on"
    card.querySelectorAll("[data-overview-student]").forEach((row) => {
      row.classList.remove("is-duplicate")
      row.removeAttribute("data-overview-duplicate")
      row.title = row.dataset.overviewStudentLabel || ""
    })

    const toggle = card.querySelector("[data-overview-highlight-toggle]")
    if (!toggle) return
    toggle.classList.add("hidden")
    toggle.classList.remove("flex")
    const checkbox = toggle.querySelector("input[type='checkbox']")
    if (checkbox) checkbox.checked = true
  }

  showHighlightToggle(card) {
    const toggle = card.querySelector("[data-overview-highlight-toggle]")
    if (!toggle) return
    toggle.classList.remove("hidden")
    toggle.classList.add("flex")
  }

  updateSummary(selectedCount, duplicateCount) {
    if (selectedCount === 0) {
      this.summaryTarget.textContent = "勾选班级卡片上的复选框，至少选择 2 个班开始比对"
    } else if (selectedCount === 1) {
      this.summaryTarget.textContent = "已选 1 个班，再选 1 个班即可比对"
    } else if (duplicateCount > 0) {
      this.summaryTarget.textContent = `已选 ${selectedCount} 个班 · 所选范围内同一学员出现在至少 2 个班即计为重复`
    } else {
      this.summaryTarget.textContent = `已选 ${selectedCount} 个班 · 所选范围内没有重复学员`
    }
  }
}
