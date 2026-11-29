import { Controller } from "@hotwired/stimulus"

// 学员搜索：输入停顿后自动提交，兼容中文输入法的组合状态
export default class extends Controller {
  connect() {
    this.composing = false
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  startComposition() {
    this.composing = true
  }

  endComposition() {
    this.composing = false
    this.queue()
  }

  queue() {
    if (this.composing) return

    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.element.requestSubmit(), 350)
  }

  submitNow() {
    clearTimeout(this.timer)
    this.element.requestSubmit()
  }
}
