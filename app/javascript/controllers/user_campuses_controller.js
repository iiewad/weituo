import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="user-campuses"
export default class extends Controller {
  static targets = ["container", "template", "empty", "count", "role", "genreSection"]

  connect() {
    this.rows().forEach((row) => {
      this.filterRow(row)
      this.toggleGenresFor(row)
    })
    this.refreshEmpty()
  }

  add(event) {
    event.preventDefault()
    const content = this.templateTarget.innerHTML.replace(/NEW_RECORD/g, Date.now())
    this.containerTarget.insertAdjacentHTML("beforeend", content)
    const row = this.rows().at(-1)
    this.filterRow(row)
    this.toggleGenresFor(row)
    this.refreshEmpty()
  }

  toggleGenres(event) {
    this.toggleGenresFor(event.currentTarget.closest(".nested-fields"))
  }

  // 班型授权只对管理员与年级主任有意义：切换角色时显示/隐藏并清空其他角色的勾选
  toggleGenresFor(row) {
    if (!row) return
    const role = row.querySelector('[data-user-campuses-target="role"]')
    const section = row.querySelector('[data-user-campuses-target="genreSection"]')
    if (!role || !section) return

    const visible = role.value === "grade_director" || role.value === "manager"
    section.classList.toggle("hidden", !visible)
    if (!visible) {
      section.querySelectorAll("input[type='checkbox']").forEach((checkbox) => {
        checkbox.checked = false
      })
    }
  }

  remove(event) {
    event.preventDefault()
    const row = event.currentTarget.closest(".nested-fields")
    const destroy = row.querySelector('input[name$="[_destroy]"]')
    // 新增行（data-new-record=true）直接移除；已有行标记 _destroy，由 Rails 在提交时删除
    if (row.dataset.newRecord === "true" || !destroy) {
      row.remove()
    } else {
      destroy.value = "true"
      row.style.display = "none"
    }
    this.refreshEmpty()
  }

  filterGrades(event) {
    this.filterRow(event.currentTarget.closest(".nested-fields"))
  }

  // 一键勾选当前校区全部年级，方便超级管理员补全空授权
  fillGrades(event) {
    event.preventDefault()
    const row = event.currentTarget.closest(".nested-fields")
    if (!row) return

    const campus = row.querySelector('[data-user-campuses-target="campuse"]')
    const campusId = campus?.value
    if (!campusId) return

    row.querySelectorAll("[data-grade-option] input[type='checkbox']").forEach((checkbox) => {
      if (checkbox.dataset.campuseId === campusId && !checkbox.disabled) {
        checkbox.checked = true
      }
    })
  }

  // 校区决定可选年级：年级归属校区，只保留所选校区自己的年级
  filterRow(row) {
    if (!row) return
    const campus = row.querySelector('[data-user-campuses-target="campuse"]')
    const grades = row.querySelector('[data-user-campuses-target="grades"]')
    if (!campus || !grades) return

    const campuseId = campus.value
    const hint = grades.querySelector("[data-grades-hint]")
    if (hint) hint.classList.toggle("hidden", !!campuseId)
    grades.querySelectorAll("[data-grade-option]").forEach((chip) => {
      const checkbox = chip.querySelector("input[type='checkbox']")
      // 只显示所选校区自己的年级：各校区存在同名年级，混排会产生歧义
      const allowed = !!campuseId && checkbox.dataset.campuseId === campuseId

      checkbox.disabled = !allowed
      if (!allowed) checkbox.checked = false
      chip.classList.toggle("hidden", !allowed)
    })
  }

  rows() {
    return Array.from(this.containerTarget.querySelectorAll(".nested-fields"))
      .filter((row) => row.style.display !== "none")
  }

  refreshEmpty() {
    const count = this.rows().length
    if (this.hasEmptyTarget) this.emptyTarget.classList.toggle("hidden", count > 0)
    if (this.hasCountTarget) this.countTarget.textContent = count
  }
}
