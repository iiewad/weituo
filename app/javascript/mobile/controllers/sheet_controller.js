import { Controller } from "@hotwired/stimulus"

const STATUS_LABELS = {
  normal: "正常",
  absent: "缺课",
  personal_leave: "事假",
  sick_leave: "病假",
  filled: "补课",
  quit: "退课",
  rejoin: "重新加入"
}

const CONFIRM_MESSAGES = {
  quit: "退课会同时更新报名状态和后续已开课课次，确定退课？",
  rejoin: "重新加入会恢复该学员之后的退课记录，确定恢复？"
}

// 考勤行的状态面板：用 weui.js 的 actionSheet 展示，提交到现有 mark 接口
export default class extends Controller {
  open(event) {
    const button = event.currentTarget
    const allowed = new Set((button.dataset.allowed || "").split(" ").filter(Boolean))
    const markUrl = button.dataset.markUrl
    const studentName = button.dataset.studentName
    let pickedStatus = null

    const menus = Object.entries(STATUS_LABELS).map(([status, label]) => ({
      label,
      className: allowed.has(status) ? "" : "m-actionsheet__cell--disabled",
      onClick: () => {
        if (allowed.has(status)) pickedStatus = status
      }
    }))

    // 提交放在 onClose 里：weui.js 的 actionSheet 是单例，关闭动画结束才释放，
    // 提前提交（退课会整页刷新）会让下一次点「改状态」弹不出面板
    weui.actionSheet(menus, [{ label: "取消" }], {
      title: `${studentName} · 改为`,
      onClose: () => {
        if (!pickedStatus) return

        const message = CONFIRM_MESSAGES[pickedStatus]
        if (message) {
          weui.confirm(message, () => this.submit(markUrl, pickedStatus))
        } else {
          this.submit(markUrl, pickedStatus)
        }
      }
    })
  }

  // 用一个临时表单提交，交给 Turbo 处理：普通状态只替换这一行（turbo_stream），
  // 退课 / 重新加入走 302 整页刷新，flash 提示正常显示
  submit(markUrl, status) {
    const token = document.querySelector("meta[name='csrf-token']")?.content
    const form = document.createElement("form")
    form.method = "post"
    form.action = markUrl
    form.style.display = "none"
    form.innerHTML = `
      <input type="hidden" name="_method" value="put">
      <input type="hidden" name="status" value="${status}">
      ${token ? `<input type="hidden" name="authenticity_token" value="${token}">` : ""}
    `

    document.body.appendChild(form)
    form.requestSubmit()
    setTimeout(() => form.remove(), 0)
  }
}
