import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="captcha"
// 登录图形验证码：点击图片或「换一张」时带时间戳重新请求，避免浏览器复用旧图。
export default class extends Controller {
  static targets = [ "image", "input" ]
  static values = { url: String }

  refresh(event) {
    event?.preventDefault()

    const url = new URL(this.urlValue, window.location.href)
    url.searchParams.set("t", Date.now().toString())
    this.imageTarget.src = url.toString()

    if (this.hasInputTarget) {
      this.inputTarget.value = ""
      this.inputTarget.focus()
    }
  }
}
