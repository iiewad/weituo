import { Controller } from "@hotwired/stimulus"

// 工作台的校区 / 学期切换：weui.js 的 actionSheet 级联选择（先选校区，再选该校区学期）
export default class extends Controller {
  static values = {
    url: String,
    campusId: Number,
    semesterId: Number,
    campuses: Array,
    semestersByCampus: Object
  }

  chooseCampus() {
    let pickedCampus = null

    this.pick(this.campusesValue, this.campusIdValue, "选择校区",
      (campus) => { pickedCampus = campus },
      () => {
        if (!pickedCampus) return

        this.pickSemesters(pickedCampus, this.semestersValueFor(pickedCampus.id))
      })
  }

  chooseSemester() {
    this.pickSemesters({ id: this.campusIdValue }, this.semestersValueFor(this.campusIdValue))
  }

  pickSemesters(campus, semesters) {
    if (!semesters.length) {
      // 该校区还没有学期：只切校区，学期交给后端落到该校区的当前学期
      this.submit({ campuse_id: campus.id })
      return
    }

    const currentId = campus.id === this.campusIdValue ? this.semesterIdValue : null
    let pickedSemester = null

    this.pick(semesters, currentId, `${campus.name || "当前校区"} · 选择学期`,
      (semester) => { pickedSemester = semester },
      () => {
        if (!pickedSemester) return

        this.submit({ campuse_id: campus.id, semester_id: pickedSemester.id })
      })
  }

  semestersValueFor(campusId) {
    return this.semestersByCampusValue[String(campusId)] || []
  }

  // onPick 只记录选中项，真正的提交放在 onClose 里：
  // weui.js 的 actionSheet 是单例，关闭动画结束（onClose）才会释放，提前跳页会让下次弹不出来
  pick(items, currentId, title, onPick, onClose) {
    if (!items.length) {
      weui.toast("当前没有可选项", 1500)
      return
    }

    const menus = items.map((item) => ({
      label: item.id === currentId ? `${item.name}（当前）` : item.name,
      onClick: () => onPick(item)
    }))

    weui.actionSheet(menus, [{ label: "取消" }], { title, onClose })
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
