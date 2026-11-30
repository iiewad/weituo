import { Controller } from "@hotwired/stimulus"

// 考勤矩阵整表共用一个实例：每个格子 / 预留浮卡只声明 wrapper 与 action。
// 之前每个格子各建一个实例，各自注册 document/window 监听，满班可达数百个实例。
export default class extends Controller {
  static targets = [ "wrapper" ]

  connect() {
    this.activeWrapper = null
    this.pinned = false
    this.closeTimer = null
    this.handleDocumentClick = (event) => {
      const wrapper = event.target.closest?.("[data-floating-card-target='wrapper']")
      if (wrapper !== this.activeWrapper) this.close()
    }
    this.handleDocumentKeydown = (event) => {
      if (event.key === "Escape") this.close()
    }
    this.handleViewportChange = () => this.close()

    document.addEventListener("click", this.handleDocumentClick)
    document.addEventListener("keydown", this.handleDocumentKeydown)
    // capture 同时监听表格内部的横向 / 纵向滚动
    window.addEventListener("scroll", this.handleViewportChange, true)
    window.addEventListener("resize", this.handleViewportChange)
  }

  disconnect() {
    this.close()
    document.removeEventListener("click", this.handleDocumentClick)
    document.removeEventListener("keydown", this.handleDocumentKeydown)
    window.removeEventListener("scroll", this.handleViewportChange, true)
    window.removeEventListener("resize", this.handleViewportChange)
  }

  wrapperFrom(event) {
    return event.currentTarget?.closest?.("[data-floating-card-target='wrapper']")
  }

  cardFor(wrapper) {
    return wrapper?.querySelector("[data-floating-card-target='card']")
  }

  toggle(event) {
    event.preventDefault()
    const wrapper = this.wrapperFrom(event)
    if (this.activeWrapper === wrapper) this.close()
    else this.open(wrapper)
  }

  handleTriggerKey(event) {
    if (event.key !== "Enter" && event.key !== " ") return
    event.preventDefault()
    this.toggle(event)
  }

  // 预留浮卡走 hover：移入展开、点击也可展开；移出延迟关闭
  hoverOpen(event) {
    event?.preventDefault?.()
    this.open(this.wrapperFrom(event))
  }

  scheduleClose(event) {
    if (this.pinned) return
    if (this.activeWrapper !== this.wrapperFrom(event)) return
    this.cancelClose()
    this.closeTimer = setTimeout(() => this.close(), 150)
  }

  cancelClose() {
    if (this.closeTimer) {
      clearTimeout(this.closeTimer)
      this.closeTimer = null
    }
  }

  pin(event) {
    const wrapper = this.wrapperFrom(event)
    if (this.activeWrapper && wrapper !== this.activeWrapper) return
    this.pinned = true
    this.cancelClose()
  }

  open(wrapper) {
    if (!wrapper) return
    if (this.activeWrapper && this.activeWrapper !== wrapper) this.close()
    this.activeWrapper = wrapper
    this.pinned = false
    this.cancelClose()

    const card = this.cardFor(wrapper)
    card.classList.remove("hidden")
    card.classList.add("flex")
    this.position(wrapper)
  }

  close() {
    this.pinned = false
    this.cancelClose()
    if (!this.activeWrapper) return

    const card = this.cardFor(this.activeWrapper)
    card?.classList.add("hidden")
    card?.classList.remove("flex")
    this.activeWrapper = null
  }

  position(wrapper) {
    const trigger = wrapper.querySelector("[data-floating-card-target='trigger']")
    const card = this.cardFor(wrapper)
    if (!trigger || !card) return

    const rect = trigger.getBoundingClientRect()
    const margin = 8
    const gap = 6
    const width = card.offsetWidth
    const height = card.offsetHeight

    const left = Math.max(margin, Math.min(rect.right - width, window.innerWidth - width - margin))
    let top = rect.bottom + gap
    if (top + height > window.innerHeight - margin) top = rect.top - height - gap

    card.style.left = `${left}px`
    card.style.top = `${Math.max(margin, top)}px`
  }
}
