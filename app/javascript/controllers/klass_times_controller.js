import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="klass-times"
// 开班时按「年级 + 教师科目」带出该学期在年级科目管理中配置的默认课次；
// 并按当前年级 + 班型过滤教师下拉（教师未配置权限 = 不限）。
export default class extends Controller {
  static targets = [ "grade", "genre", "teacher", "times", "semester" ]
  static values = { times: Object, subjects: Object, teacherScopes: Object }

  apply() {
    // 年级是一组单选按钮，取当前勾选的那个
    const grade = this.gradeTargets.find((radio) => radio.checked)?.value
    this.filterTeachers(grade, this.genreTargets.find((radio) => radio.checked)?.value)
    const subject = this.subjectsValue[this.teacherTarget.value]
    // 开班抽屉按所选学期取默认课次；编辑表单没有学期选择，沿用当前学期的配置
    const timesMap = this.hasSemesterTarget ? (this.timesValue[this.semesterTarget.value] || {}) : this.timesValue
    const times = grade && subject ? timesMap[`${grade}-${subject}`] : null

    // 没有配置时清空，避免保留上一个组合的课次
    this.timesTarget.value = times || ""
  }

  // 不在该年级 + 班型权限内的教师置为 disabled：浏览器会自动取消已选中的禁用项，
  // search-select 的候选列表也会跳过禁用项
  filterTeachers(grade, genre) {
    if (!this.hasTeacherTarget) return

    const scopes = this.teacherScopesValue || {}
    this.teacherTarget.querySelectorAll("option").forEach((option) => {
      const scope = scopes[option.value]
      if (!scope || !option.value) return
      const gradeOk = scope.g.length === 0 || (grade && scope.g.map(String).includes(grade))
      const genreOk = scope.n.length === 0 || (genre && scope.n.includes(genre))
      option.disabled = !(gradeOk && genreOk)
    })
  }
}
