import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="course-time-slot"
// 考勤表表头的时段可点击调整：留空表示跟随班级默认时段。
export default class extends Controller {
  static targets = [ "modal", "form", "title", "current", "select" ]

  open(event) {
    const data = event.currentTarget.dataset

    this.formTarget.action = data.courseTimeSlotUrl
    this.titleTarget.textContent = `第 ${data.courseTimeSlotSeq} 课`
    this.currentTarget.textContent = data.courseTimeSlotCurrentLabel
    this.selectTarget.value = data.courseTimeSlotCurrentId || ""
    this.modalTarget.showModal()
  }
}
