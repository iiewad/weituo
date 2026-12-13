import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="course-settings"
// 考勤表表头的日期 / 教室 / 时段都可点开「课次设置」：
// 已开课课次可改开课日期（可顺延后续已开课课次），教室与时段留空表示跟随班级默认。
export default class extends Controller {
  static targets = [
    "modal", "form", "title", "hint", "date", "dateHint", "interval", "cascade",
    "cascadeRow", "cascadeEmpty", "preview", "classroom", "timeSlot"
  ]

  open(event) {
    const data = event.currentTarget.closest("[data-course-settings-url]").dataset
    const started = data.courseSettingsStarted === "true"

    this.seq = data.courseSettingsSeq
    this.laterSeqs = (data.courseSettingsLaterSeqs || "").split(",").filter(Boolean).map(Number)

    this.formTarget.action = data.courseSettingsUrl
    this.titleTarget.textContent = `第 ${this.seq} 课`
    this.hintTarget.textContent = `当前：${data.courseSettingsClassroomLabel} · ${data.courseSettingsTimeSlotLabel}`
    this.classroomTarget.value = data.courseSettingsClassroomId || ""
    this.timeSlotTarget.value = data.courseSettingsTimeSlotId || ""

    this.dateTarget.value = data.courseSettingsStartDate || ""
    this.dateTarget.disabled = !started
    this.dateTarget.required = started
    this.cascadeTarget.checked = false
    this.cascadeTarget.disabled = !started
    this.intervalTarget.value = 7
    this.intervalTarget.disabled = !started
    this.dateHintTarget.textContent = started
      ? "修改已开课课次的日期；后面的已开课课次可选择按间隔顺延。"
      : "尚未开课，开课后才能修改日期；教室与时段可先设置。"

    const hasLater = started && this.laterSeqs.length > 0
    this.cascadeRowTarget.classList.toggle("hidden", !hasLater)
    this.cascadeEmptyTarget.classList.toggle("hidden", !started || hasLater)

    this.updatePreview()
    this.modalTarget.showModal()
  }

  updatePreview() {
    if (this.laterSeqs.length === 0) {
      this.previewTarget.textContent = ""
      return
    }

    const first = this.laterSeqs[0]
    const last = this.laterSeqs[this.laterSeqs.length - 1]
    const range = first === last
      ? `第 ${first} 课`
      : `第 ${first}–${last} 课（共 ${this.laterSeqs.length} 次）`

    if (!this.cascadeTarget.checked) {
      this.previewTarget.textContent = `只改第 ${this.seq} 课，${range}保持原日期。`
      return
    }

    const base = parseDate(this.dateTarget.value)
    if (!base) {
      this.previewTarget.textContent = "选择开课日期后会在这里预览顺延结果。"
      return
    }

    const interval = parseInterval(this.intervalTarget.value)
    const end = addDays(base, interval * this.laterSeqs.length)
    this.previewTarget.textContent =
      `${range}从 ${mmdd(addDays(base, interval))} 起按 ${interval} 天顺延，至 ${mmdd(end)}。`
  }
}

function parseDate(value) {
  const matched = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value || "")
  if (!matched) return null

  return new Date(Date.UTC(Number(matched[1]), Number(matched[2]) - 1, Number(matched[3])))
}

function parseInterval(value) {
  const interval = parseInt(value, 10)
  if (Number.isNaN(interval)) return 7

  return Math.min(Math.max(interval, 0), 365)
}

function addDays(date, days) {
  return new Date(date.getTime() + days * 24 * 60 * 60 * 1000)
}

function mmdd(date) {
  const month = String(date.getUTCMonth() + 1).padStart(2, "0")
  const day = String(date.getUTCDate()).padStart(2, "0")

  return `${month}-${day}`
}
