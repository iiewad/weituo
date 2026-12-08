import { Controller } from "@hotwired/stimulus"

// 成绩修正表单：科目较多时实时统计已录科目数；回车在分数之间顺序跳转（跳过选填的日校排名），
// 最后一个字段回车直接提交，减少抽屉里的滚动与鼠标操作。
export default class extends Controller {
  static targets = ["score", "field", "entered", "badge"]

  connect() {
    this.refresh()
  }

  refresh() {
    const entered = this.scoreTargets.filter((input) => input.value.trim() !== "").length
    this.enteredTargets.forEach((target) => { target.textContent = entered })
    if (!this.hasBadgeTarget) return

    const anyEntered = entered > 0
    this.badgeTarget.textContent = anyEntered ? "已录" : "未录"
    this.badgeTarget.classList.toggle("badge-soft", anyEntered)
    this.badgeTarget.classList.toggle("badge-success", anyEntered)
    this.badgeTarget.classList.toggle("badge-ghost", !anyEntered)
  }

  nextOnEnter(event) {
    if (event.key !== "Enter") return
    event.preventDefault()

    const fields = this.fieldTargets
    let next = fields[fields.indexOf(event.target) + 1]
    // 日校排名是选填项，回车顺序里跳过，避免每科多停一次
    if (next?.dataset.examScoreOptional === "true") next = fields[fields.indexOf(next) + 1]

    if (next) {
      next.focus()
      next.select()
    } else {
      this.element.querySelector("form")?.requestSubmit()
    }
  }
}
