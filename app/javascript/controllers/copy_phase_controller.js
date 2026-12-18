import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="copy-phase"
// 复制抽屉切换班级阶段时同步默认上课日：第一阶段周六班，第二阶段周日班；
// 并按所选科目 + 年级 + 班型过滤教师下拉。
export default class extends Controller {
  static targets = [ "phase", "dayType", "subject", "teacher" ]
  static values = { teacherScopes: Object, teacherSubjects: Object }

  connect() {
    this.syncSubjectFromTeacher()
    if (this.hasTeacherTarget) this.filterTeachers()
  }

  syncDayType() {
    if (!this.hasDayTypeTarget) return
    const phase = this.phaseTargets.find((radio) => radio.checked)?.value
    if (!phase) return
    this.dayTypeTarget.value = phase === "2" ? "sunday" : "saturday"
  }

  // 切换科目 / 年级 / 班型 / 教师后重新过滤教师，并同步科目锁定状态
  refresh() {
    this.filterTeachers()
    this.syncSubjectFromTeacher()
  }

  // 选中教师时科目跟随教师并锁定；未选教师时开放科目选择
  syncSubjectFromTeacher() {
    if (!this.hasSubjectTarget || !this.hasTeacherTarget) return

    const teacherSubject = this.teacherTarget.value ? this.teacherSubjectsValue[this.teacherTarget.value] : null
    if (teacherSubject) {
      this.subjectTarget.value = String(teacherSubject)
      this.subjectTarget.disabled = true
    } else {
      this.subjectTarget.disabled = false
    }
  }

  filterTeachers() {
    if (!this.hasTeacherTarget) return

    const grade = this.element.querySelector("select[name='semester_klass[grade_id]']")?.value || ""
    const genre = this.element.querySelector("select[name='semester_klass[genre]']")?.value || ""
    const subject = this.hasSubjectTarget ? this.subjectTarget.value : ""
    const scopes = this.teacherScopesValue || {}
    const subjects = this.teacherSubjectsValue || {}

    this.teacherTarget.querySelectorAll("option").forEach((option) => {
      if (!option.value) return

      const scope = scopes[option.value]
      const gradeOk = !scope || scope.g.length === 0 || (grade && scope.g.map(String).includes(grade))
      const genreOk = !scope || scope.n.length === 0 || (genre && scope.n.includes(genre))
      const teacherSubject = subjects[option.value]
      const subjectOk = subject && teacherSubject != null && String(teacherSubject) === String(subject)
      option.disabled = !(gradeOk && genreOk && subjectOk)
    })

    if (this.teacherTarget.value) {
      const selected = this.teacherTarget.selectedOptions[0]
      if (selected?.disabled) this.teacherTarget.value = ""
    }
  }
}
