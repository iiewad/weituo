import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="reservation-prefilter"
// 学员名单抽屉的预留候选项按年级 / 科目 / 班型预筛选：重新加载当前抽屉 frame，并保留预留模式。
export default class extends Controller {
  static targets = [ "grade", "subject", "genre" ]
  static values = { url: String, frame: String }

  apply() {
    const url = new URL(this.urlValue, window.location.origin)
    url.searchParams.set("reservation_grade_id", this.gradeTarget.value)
    url.searchParams.set("reservation_subject_id", this.subjectTarget.value)
    url.searchParams.set("reservation_genre", this.genreTarget.value)

    const frame = document.getElementById(this.frameValue)
    if (frame) frame.src = url.toString()
  }
}
