import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="course-classroom"
// 考勤表表头的教室名可点击调整：留空表示跟随班级默认教室。
export default class extends Controller {
  static targets = [ "modal", "form", "title", "current", "select" ]

  open(event) {
    const data = event.currentTarget.dataset

    this.formTarget.action = data.courseClassroomUrl
    this.titleTarget.textContent = `第 ${data.courseClassroomSeq} 课`
    this.currentTarget.textContent = data.courseClassroomCurrentLabel
    this.selectTarget.value = data.courseClassroomCurrentId || ""
    this.modalTarget.showModal()
  }
}
