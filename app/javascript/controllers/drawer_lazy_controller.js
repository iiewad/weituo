import { Controller } from "@hotwired/stimulus"

// 列表行的详情抽屉：勾选打开时才设置 turbo-frame 的 src，避免每行预渲染表单与历史。
export default class extends Controller {
  static targets = ["toggle", "frame"]
  static values = { src: String }

  connect() {
    if (this.toggleTarget.checked) this.load()
  }

  load() {
    if (!this.toggleTarget.checked) return
    const frame = this.frameTarget
    if (frame.src) return
    frame.src = this.srcValue
  }
}
