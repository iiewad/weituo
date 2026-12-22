import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="klass-times"
// 开班时按「年级 + 科目」带出该学期在年级科目管理中配置的默认课次；
// 并按当前科目 + 年级 + 班型过滤教师下拉（教师未配置权限 = 不限）。
export default class extends Controller {
  static targets = [ "grade", "genre", "subject", "teacher", "times", "semester" ]
  static values = { times: Object, subjects: Object, teacherScopes: Object, subjectLocked: Boolean, teacherLocksSubject: Boolean }

  connect() {
    this.syncSubjectFromTeacher()
    // 抽屉打开时先按默认选中的科目 / 年级 / 班型过滤一次教师，避免初始列出无权限教师
    if (this.hasTeacherTarget && !this.teacherTarget.value) {
      this.filterTeachers(this.currentGrade(), this.currentGenre(), this.currentSubject())
    }
  }

  apply(event) {
    if (this.hasSubjectTarget && event?.target === this.subjectTarget) {
      this.clearMismatchedTeacher()
    } else {
      this.syncSubjectFromTeacher()
    }
    const grade = this.currentGrade()
    this.filterTeachers(grade, this.currentGenre(), this.currentSubject())
    const subject = this.hasSubjectTarget ? this.subjectTarget.value : this.subjectsValue[this.teacherTarget.value]
    // 开班抽屉按所选学期取默认课次；编辑表单没有学期选择，沿用班级所属学期的配置
    const timesMap = this.hasSemesterTarget ? (this.timesValue[this.semesterTarget.value] || {}) : this.timesValue
    const times = grade && subject ? timesMap[`${grade}-${subject}`] : null

    // 没有配置时清空，避免保留上一个组合的课次
    this.timesTarget.value = times || ""
  }

  currentGrade() {
    return this.gradeTargets.find((radio) => radio.checked)?.value
  }

  currentGenre() {
    return this.genreTargets.find((radio) => radio.checked)?.value
  }

  currentSubject() {
    return this.hasSubjectTarget ? this.subjectTarget.value : ""
  }

  // 选中教师时科目跟随教师；新建班锁定科目，已有空班保持可改，结构字段已锁的班始终禁用
  syncSubjectFromTeacher() {
    if (!this.hasSubjectTarget) return

    if (this.subjectLockedValue) {
      this.subjectTarget.disabled = true
      return
    }

    const teacherSubject = this.hasTeacherTarget && this.teacherTarget.value ? this.subjectsValue[this.teacherTarget.value] : null
    if (teacherSubject) {
      this.subjectTarget.value = teacherSubject
      this.subjectTarget.disabled = this.teacherLocksSubjectValue
    } else {
      this.subjectTarget.disabled = false
    }
  }

  // 空班切换科目后，原教师若不带新科目则清空，并同步 search-select 的显示
  clearMismatchedTeacher() {
    if (!this.hasTeacherTarget || !this.teacherTarget.value || !this.hasSubjectTarget) return

    const teacherSubject = this.subjectsValue[this.teacherTarget.value]
    if (teacherSubject != null && String(teacherSubject) === String(this.subjectTarget.value)) return

    this.teacherTarget.value = ""
    const searchSelectElement = this.teacherTarget.closest("[data-controller~='search-select']")
    const searchSelect = searchSelectElement &&
      this.application.getControllerForElementAndIdentifier(searchSelectElement, "search-select")
    if (searchSelect?.syncInput) searchSelect.syncInput()
  }

  // 不在所选科目、该年级或班型权限内的教师置为 disabled：浏览器会自动取消已选中的禁用项，
  // search-select 的候选列表也会跳过禁用项
  filterTeachers(grade, genre, subject) {
    if (!this.hasTeacherTarget) return

    const scopes = this.teacherScopesValue || {}
    const subjects = this.subjectsValue || {}
    this.teacherTarget.querySelectorAll("option").forEach((option) => {
      if (!option.value) return

      const scope = scopes[option.value]
      const gradeOk = !scope || scope.g.length === 0 || (grade && scope.g.map(String).includes(grade))
      const genreOk = !scope || scope.n.length === 0 || (genre && scope.n.includes(genre))
      const teacherSubject = subjects[option.value]
      const subjectOk = subject && teacherSubject != null && String(teacherSubject) === String(subject)
      option.disabled = !(gradeOk && genreOk && subjectOk)
    })
  }
}
