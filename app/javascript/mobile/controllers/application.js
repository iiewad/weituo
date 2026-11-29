import { Application } from "@hotwired/stimulus"

// 手机端独立的 Stimulus 实例，桌面端的 24 个控制器不会加载进 /m 页面
const application = Application.start()

application.debug = false
window.MobileStimulus = application

export { application }
