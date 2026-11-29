import { Controller } from "@hotwired/stimulus"

// 工作台的校区切换：weui.js 的 actionSheet 选择校区；学期统一取学期管理里的当前学期
export default class extends Controller {
  static values = {
    url: String,
    campusId: Number,
    campuses: Array
  }

  chooseCampus() {
    if (!this.campusesValue.length) {
      weui.toast("当前没有可选项", 1500)
      return
    }

    let picked = null
    const menus = this.campusesValue.map((campuse) => ({
      label: campuse.id === this.campusIdValue ? `${campuse.name}（当前）` : campuse.name,
      onClick: () => { picked = campuse }
    }))

    // weui.js 的 actionSheet 是单例，关闭动画结束（onClose）才会释放，提前跳页会让下次弹不出来
    weui.actionSheet(menus, [{ label: "取消" }], {
      title: "选择校区",
      onClose: () => { if (picked) this.submit({ campuse_id: picked.id }) }
    })
  }

  submit(params) {
    const token = document.querySelector("meta[name='csrf-token']")?.content
    const form = document.createElement("form")
    form.method = "post"
    form.action = this.urlValue
    form.style.display = "none"
    form.innerHTML = `
      <input type="hidden" name="_method" value="patch">
      ${Object.entries(params).map(([name, value]) => `<input type="hidden" name="${name}" value="${value}">`).join("")}
      ${token ? `<input type="hidden" name="authenticity_token" value="${token}">` : ""}
    `

    document.body.appendChild(form)
    form.requestSubmit()
    setTimeout(() => form.remove(), 0)
  }
}
