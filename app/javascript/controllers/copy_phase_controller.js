import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="copy-phase"
// 复制抽屉切换班级阶段时同步默认上课日：第一阶段周六班，第二阶段周日班。
export default class extends Controller {
  static targets = [ "phase", "dayType" ]

  syncDayType() {
    if (!this.hasDayTypeTarget) return
    const phase = this.phaseTargets.find((radio) => radio.checked)?.value
    if (!phase) return
    this.dayTypeTarget.value = phase === "2" ? "sunday" : "saturday"
  }
}
