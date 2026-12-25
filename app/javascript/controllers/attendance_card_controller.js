import { Controller } from "@hotwired/stimulus"

// 考勤矩阵整表共用一张浮层卡片：点击格子时才向服务端取该格的操作内容。
// 之前每个格子都在首屏渲染一张带按钮表单的浮层，满班（30 人 × 16 课次）会产生
// 上千个 <form>，响应体超过 1MB。现在首屏只有状态徽标，点开才加载一张卡片。
export default class extends Controller {
  static targets = [
    "card", "makeupFilledModal", "makeupFilledForm", "makeupFilledDate", "makeupFilledTimeSlot", "makeupFilledRemark",
    "makeupFilledSummary", "makeupFilledTitle", "makeupFilledSubmit"
  ]

  connect() {
    this.activeTrigger = null
    this.request = null
    this.handleDocumentClick = (event) => {
      if (event.target.closest?.("[data-attendance-card-target='trigger']")) return
      if (event.target.closest?.("dialog")) return
      if (this.hasCardTarget && this.cardTarget.contains(event.target)) return
      this.close()
    }
    this.handleKeydown = (event) => {
      if (event.key === "Escape") this.close()
    }
    this.handleViewportChange = () => this.close()

    document.addEventListener("click", this.handleDocumentClick)
    document.addEventListener("keydown", this.handleKeydown)
    // capture 同时监听表格内部的横向 / 纵向滚动
    window.addEventListener("scroll", this.handleViewportChange, true)
    window.addEventListener("resize", this.handleViewportChange)
  }

  disconnect() {
    this.close()
    document.removeEventListener("click", this.handleDocumentClick)
    document.removeEventListener("keydown", this.handleKeydown)
    window.removeEventListener("scroll", this.handleViewportChange, true)
    window.removeEventListener("resize", this.handleViewportChange)
  }

  async open(event) {
    event.preventDefault()
    if (!this.hasCardTarget) return

    const trigger = event.currentTarget

    if (this.activeTrigger === trigger && this.visible) {
      this.close()
      return
    }

    this.request?.abort()
    const request = new AbortController()
    this.request = request

    this.setActiveTrigger(trigger)
    this.reveal()
    this.render('<p class="text-xs text-base-content/50">加载中…</p>')
    this.position()

    try {
      const response = await fetch(trigger.dataset.cardUrl, {
        headers: { Accept: "text/html" },
        credentials: "same-origin",
        signal: request.signal
      })
      if (!response.ok || response.redirected) throw new Error(`status ${response.status}`)

      const html = await response.text()
      if (request.signal.aborted) return

      this.render(html)
      this.position()
    } catch (error) {
      if (error.name === "AbortError") return
      this.render('<p class="text-xs text-error">考勤信息加载失败，请刷新页面后重试</p>')
      this.position()
    }
  }

  // 补课销假：点击操作卡里的按钮时先弹登记弹窗，确认后才带日期时间与备注提交
  openMakeupFilled(event) {
    event.preventDefault()
    if (!this.hasMakeupFilledModalTarget) return

    const trigger = event.currentTarget
    const editing = trigger.dataset.makeupFilledDate !== undefined
    if (this.hasMakeupFilledFormTarget) this.makeupFilledFormTarget.action = trigger.dataset.makeupFilledUrl || ""
    if (this.hasMakeupFilledSummaryTarget) this.makeupFilledSummaryTarget.textContent = trigger.dataset.makeupFilledSummary || "—"
    if (this.hasMakeupFilledTitleTarget) this.makeupFilledTitleTarget.textContent = trigger.dataset.makeupFilledTitle || "补课销假登记"
    if (this.hasMakeupFilledSubmitTarget) this.makeupFilledSubmitTarget.value = trigger.dataset.makeupFilledSubmit || "确认补课销假"
    if (this.hasMakeupFilledDateTarget) {
      this.makeupFilledDateTarget.value = editing ? trigger.dataset.makeupFilledDate : this.localDateValue()
    }
    if (this.hasMakeupFilledTimeSlotTarget) {
      this.makeupFilledTimeSlotTarget.value = editing
        ? (trigger.dataset.makeupFilledTimeSlotId || "")
        : (trigger.dataset.makeupFilledDefaultSlotId || "")
    }
    if (this.hasMakeupFilledRemarkTarget) this.makeupFilledRemarkTarget.value = trigger.dataset.makeupFilledRemark || ""

    this.makeupFilledModalTarget.showModal()
  }

  closeMakeupFilled() {
    if (this.hasMakeupFilledModalTarget) this.makeupFilledModalTarget.close()
    this.close()
  }

  cancelMakeupFilled() {
    if (this.hasMakeupFilledModalTarget) this.makeupFilledModalTarget.close()
  }

  localDateValue(date = new Date()) {
    const pad = (value) => String(value).padStart(2, "0")
    return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`
  }

  close() {
    this.request?.abort()
    this.request = null
    if (!this.hasCardTarget) return
    this.cardTarget.classList.add("hidden")
    this.cardTarget.classList.remove("flex")
    this.setActiveTrigger(null)
  }

  get visible() {
    return this.hasCardTarget && !this.cardTarget.classList.contains("hidden")
  }

  reveal() {
    this.cardTarget.classList.remove("hidden")
    this.cardTarget.classList.add("flex")
  }

  render(html) {
    this.cardTarget.innerHTML = html
  }

  setActiveTrigger(trigger) {
    this.activeTrigger?.setAttribute("aria-expanded", "false")
    this.activeTrigger = trigger
    trigger?.setAttribute("aria-expanded", "true")
  }

  // 浮卡贴着格子显示：默认在下方，空间不足时翻到上方
  position() {
    if (!this.activeTrigger || !this.hasCardTarget) return

    const rect = this.activeTrigger.getBoundingClientRect()
    const margin = 8
    const gap = 6
    const width = this.cardTarget.offsetWidth
    const height = this.cardTarget.offsetHeight

    const left = Math.max(margin, Math.min(rect.right - width, window.innerWidth - width - margin))
    let top = rect.bottom + gap
    if (top + height > window.innerHeight - margin) top = rect.top - height - gap

    this.cardTarget.style.left = `${left}px`
    this.cardTarget.style.top = `${Math.max(margin, top)}px`
  }
}
