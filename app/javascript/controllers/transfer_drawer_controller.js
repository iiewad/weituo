import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="transfer-drawer"
// 工具栏「转出」打开弹窗时由 attendance-select 调用 prepare()，
// 按已选学员隐藏其已在的班级，并支持按科目 / 班型筛选目标班。
export default class extends Controller {
  static targets = [
    "form", "subjectFilter", "genreFilter", "empty", "submit", "option"
  ]

  connect() {
    this.enrolledIds = new Set()
  }

  prepare({ enrolledIds = [], subjectId = "", genre = "" } = {}) {
    this.enrolledIds = new Set(enrolledIds.map(String))
    this.resetFilters()
    // 默认按当前班级科目 / 班型筛选；若目标班没有该值，select 会自动回落到「全部」
    if (this.hasSubjectFilterTarget && subjectId) this.subjectFilterTarget.value = subjectId
    if (this.hasGenreFilterTarget && genre) this.genreFilterTarget.value = genre
    this.applyFilters()
  }

  applyFilters() {
    const subject = this.hasSubjectFilterTarget ? this.subjectFilterTarget.value : ""
    const genre = this.hasGenreFilterTarget ? this.genreFilterTarget.value : ""
    let visibleCount = 0

    this.optionTargets.forEach((option) => {
      const matched = !this.enrolledIds.has(option.dataset.classId) &&
        (!subject || option.dataset.subjectId === subject) &&
        (!genre || option.dataset.genre === genre)

      option.classList.toggle("hidden", !matched)

      if (matched) {
        visibleCount += 1
      } else {
        const radio = option.querySelector("input[type='radio']")
        if (radio?.checked) radio.checked = false
      }
    })

    if (this.hasEmptyTarget) this.emptyTarget.classList.toggle("hidden", visibleCount > 0)
    if (this.hasSubmitTarget) this.submitTarget.disabled = visibleCount === 0
  }

  resetFilters() {
    if (this.hasSubjectFilterTarget) this.subjectFilterTarget.value = ""
    if (this.hasGenreFilterTarget) this.genreFilterTarget.value = ""
  }
}
