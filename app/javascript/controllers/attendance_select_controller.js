import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="attendance-select"
// 考勤表勾选学员后，工具栏「预留 / 移出 / 转出 / 退课 / 排除预留统计」把勾选学员带入对应弹窗或抽屉确认。
export default class extends Controller {
  static targets = [
    "rowCheckbox", "selectAll", "count", "reserveButton", "removeButton", "quitButton", "transferButton",
    "purgeButton",
    "excludeButton", "excludeToggle", "excludeList", "excludeEmpty", "excludeSkipped", "excludeSubmit",
    "reserveToggle", "removeModal", "quitModal", "purgeModal",
    "reserveList", "reserveEmpty", "reserveSubmit", "reserveSkipped",
    "reserveClassPane", "reserveJoinPane", "reserveJoinSelect", "reserveModeHint",
    "removeList", "removeSubmit", "quitList", "quitSubmit", "purgeList", "purgeSubmit",
    "transferModal", "transferForm", "transferSummary", "transferList", "transferSubmit", "transferSubjectFilter",
    "makeupModal", "makeupCourseId", "makeupCourseLabel", "makeupStudent", "makeupEmpty", "makeupSubmit",
    "makeupDate", "makeupTimeSlot", "makeupRemark"
  ]

  connect() {
    this.afterStreamRender = () => requestAnimationFrame(() => this.refresh())
    this.reserveEligibleCount = 0
    document.addEventListener("turbo:before-stream-render", this.afterStreamRender)
    this.refresh()
  }

  disconnect() {
    document.removeEventListener("turbo:before-stream-render", this.afterStreamRender)
  }

  toggleAll() {
    const checked = this.selectAllTarget.checked
    this.visibleCheckboxes().forEach((checkbox) => { checkbox.checked = checked })
    this.refresh()
  }

  refresh() {
    const selected = this.selected()
    if (this.hasCountTarget) {
      this.countTarget.textContent = selected.length > 0 ? `已选 ${selected.length} 人` : ""
    }
    if (this.hasReserveButtonTarget) {
      this.reserveButtonTarget.disabled = !selected.some((checkbox) => checkbox.dataset.reserveEligible === "true")
    }
    if (this.hasRemoveButtonTarget) {
      // 已开课的班级名单以考勤为准，不能移出学员，改用退课 / 转出
      const removeAvailable = this.removeButtonTarget.dataset.removeAvailable !== "false"
      this.removeButtonTarget.disabled = !removeAvailable || selected.length === 0
    }
    if (this.hasQuitButtonTarget) this.quitButtonTarget.disabled = selected.length === 0
    if (this.hasPurgeButtonTarget) this.purgeButtonTarget.disabled = selected.length === 0
    if (this.hasExcludeButtonTarget) {
      this.excludeButtonTarget.disabled = !selected.some((checkbox) => checkbox.dataset.excludeEligible === "true")
    }
    if (this.hasTransferButtonTarget) {
      // 未开课的班级没有可选的转出课次，转出保持禁用，学员改走「移出」
      const transferAvailable = this.transferButtonTarget.dataset.transferAvailable !== "false"
      this.transferButtonTarget.disabled = !transferAvailable || selected.length === 0 || this.transferButtonTarget.dataset.hasTargets !== "true"
    }
    if (this.hasSelectAllTarget) {
      const visible = this.visibleCheckboxes()
      this.selectAllTarget.checked = visible.length > 0 && visible.every((checkbox) => checkbox.checked)
    }
  }

  openReserve() {
    const selected = this.selected()
    const eligible = selected.filter((checkbox) => checkbox.dataset.reserveEligible === "true")
    if (this.hasReserveListTarget) this.renderList(this.reserveListTarget, eligible)
    if (this.hasReserveEmptyTarget) this.reserveEmptyTarget.classList.toggle("hidden", eligible.length > 0)
    this.reserveEligibleCount = eligible.length
    if (this.hasReserveSkippedTarget) {
      const skipped = selected.filter((checkbox) => checkbox.dataset.reserveEligible !== "true")
      this.reserveSkippedTarget.textContent = skipped.length > 0
        ? `以下 ${skipped.length} 名学员已预留或不在班，无需重复预留：${skipped.map((checkbox) => checkbox.dataset.studentName).join("、")}`
        : ""
    }

    const defaultMode = this.element.querySelector("#reserve-drawer input[name='mode'][value='reserve']")
    if (defaultMode) defaultMode.checked = true
    this.applyReserveMode()
    if (this.hasReserveToggleTarget) this.reserveToggleTarget.checked = true
  }

  switchReserveMode() {
    this.applyReserveMode()
  }

  currentReserveMode() {
    const checked = this.element.querySelector("#reserve-drawer input[name='mode']:checked")
    return checked ? checked.value : "reserve"
  }

  applyReserveMode() {
    const mode = this.currentReserveMode()
    if (this.hasReserveClassPaneTarget) this.reserveClassPaneTarget.classList.toggle("hidden", mode === "join")
    if (this.hasReserveJoinPaneTarget) this.reserveJoinPaneTarget.classList.toggle("hidden", mode !== "join")

    if (this.hasReserveModeHintTarget) {
      const hints = {
        reserve: "仅登记到预留表，不会直接加入下学期班级，也不会修改学员当前年级；可在「预留表」中修改、取消或后续分班。",
        join: "直接把所选学员加入下学期已有班级，同时把预留标记为已进班；学员年级须与所选班级年级一致。",
        create: "直接在下学期按上方目标年级 / 班型 / 教师 / 阶段开设新班级并加入所选学员，同时把预留标记为已进班；年级与班型须在授权范围内，学员年级须与目标年级一致。"
      }
      this.reserveModeHintTarget.textContent = hints[mode] || ""
    }

    if (this.hasReserveSubmitTarget) {
      const labels = { reserve: "确认预留", join: "确认加入班级", create: "开设新班级并加入" }
      this.reserveSubmitTarget.value = labels[mode] || "确认"
      const hasJoinChoice = this.hasReserveJoinSelectTarget &&
        Array.from(this.reserveJoinSelectTarget.options).some((option) => option.value)
      const blocked = mode === "join" && !hasJoinChoice
      this.reserveSubmitTarget.disabled = this.reserveEligibleCount === 0 || blocked
    }
  }

  openRemove() {
    const selected = this.selected()
    this.renderList(this.removeListTarget, selected)
    if (this.hasRemoveSubmitTarget) this.removeSubmitTarget.disabled = selected.length === 0
    this.removeModalTarget.showModal()
  }

  openPurge() {
    const selected = this.selected()
    this.renderList(this.purgeListTarget, selected)
    if (this.hasPurgeSubmitTarget) this.purgeSubmitTarget.disabled = selected.length === 0
    this.purgeModalTarget.showModal()
  }

  openQuit() {
    const selected = this.selected()
    this.renderList(this.quitListTarget, selected)
    if (this.hasQuitSubmitTarget) this.quitSubmitTarget.disabled = selected.length === 0
    this.quitModalTarget.showModal()
  }

  // 排除预留统计：只把本学期未排除的学员带进抽屉，已排除 / 审批中的列出提示
  openExclude() {
    const selected = this.selected()
    const eligible = selected.filter((checkbox) => checkbox.dataset.excludeEligible === "true")
    if (this.hasExcludeListTarget) this.renderList(this.excludeListTarget, eligible)
    if (this.hasExcludeEmptyTarget) this.excludeEmptyTarget.classList.toggle("hidden", eligible.length > 0)
    if (this.hasExcludeSubmitTarget) this.excludeSubmitTarget.disabled = eligible.length === 0
    if (this.hasExcludeSkippedTarget) {
      const skipped = selected.filter((checkbox) => checkbox.dataset.excludeEligible !== "true")
      this.excludeSkippedTarget.textContent = skipped.length > 0
        ? `以下 ${skipped.length} 名学员本学期已排除或审批中，将跳过：${skipped.map((checkbox) => checkbox.dataset.studentName).join("、")}`
        : ""
    }
    if (this.hasExcludeToggleTarget) this.excludeToggleTarget.checked = true
  }

  openMakeup(event) {
    if (!this.hasMakeupModalTarget) return

    const courseId = event?.currentTarget?.dataset.makeupCourseId || ""
    const courseLabel = event?.currentTarget?.dataset.makeupCourseLabel || "—"
    const courseDate = event?.currentTarget?.dataset.makeupCourseDate || ""
    const courseSlotId = event?.currentTarget?.dataset.makeupCourseSlotId || ""
    if (this.hasMakeupCourseIdTarget) this.makeupCourseIdTarget.value = courseId
    if (this.hasMakeupCourseLabelTarget) this.makeupCourseLabelTarget.textContent = courseLabel
    if (this.hasMakeupDateTarget) this.makeupDateTarget.value = courseDate
    if (this.hasMakeupTimeSlotTarget) this.makeupTimeSlotTarget.value = courseSlotId
    if (this.hasMakeupRemarkTarget) this.makeupRemarkTarget.value = ""

    if (this.hasMakeupStudentTarget) {
      const select = this.makeupStudentTarget
      select.value = ""
      Array.from(select.options).forEach((option) => {
        if (!option.value) return
        const courseIds = (option.dataset.courseIds || "").split(",")
        const matched = courseId !== "" && courseIds.includes(courseId)
        option.hidden = !matched
        option.disabled = !matched
      })
    }

    const available = this.hasMakeupStudentTarget
      ? Array.from(this.makeupStudentTarget.options).filter((option) => option.value && !option.disabled).length
      : 0
    if (this.hasMakeupEmptyTarget) this.makeupEmptyTarget.classList.toggle("hidden", available > 0)
    if (this.hasMakeupSubmitTarget) this.makeupSubmitTarget.disabled = available === 0

    this.makeupModalTarget.showModal()
  }

  openTransfer(event) {
    const selected = this.selected()
    if (selected.length === 0) return

    this.renderList(this.transferListTarget, selected)
    const enrolledIds = new Set()
    selected.forEach((checkbox) => {
      (checkbox.dataset.enrolledTargetIds || "").split(",").filter(Boolean).forEach((id) => enrolledIds.add(id))
    })

    const action = event.currentTarget.dataset.transferUrl
    const subjectId = event.currentTarget.dataset.transferSubjectId
    const genre = event.currentTarget.dataset.transferGenre
    if (this.hasTransferFormTarget && action) this.transferFormTarget.action = action
    if (this.hasTransferSummaryTarget) {
      this.transferSummaryTarget.textContent = `将 ${selected.length} 名学员转出，请选择要转入的班级。`
    }
    if (this.hasTransferSubjectFilterTarget) this.transferSubjectFilterTarget.value = ""
    if (this.hasTransferSubmitTarget) this.transferSubmitTarget.disabled = false

    const drawer = this.application.getControllerForElementAndIdentifier(this.element, "transfer-drawer")
    drawer?.prepare({ enrolledIds: [ ...enrolledIds ], subjectId, genre })
    if (this.hasTransferModalTarget) this.transferModalTarget.showModal()
  }

  closeTransfer() {
    if (this.hasTransferModalTarget) this.transferModalTarget.close()
  }

  renderList(list, selected) {
    list.replaceChildren()
    selected.forEach((checkbox) => {
      const input = document.createElement("input")
      input.type = "hidden"
      input.name = list.dataset.inputName
      input.value = list.dataset.valueKey === "ks" ? checkbox.dataset.ksId : checkbox.value
      const badge = document.createElement("span")
      badge.className = "badge badge-ghost badge-sm"
      badge.textContent = checkbox.dataset.studentName
      list.append(input, badge)
    })
  }

  selected() {
    return this.rowCheckboxTargets.filter((checkbox) => checkbox.checked)
  }

  visibleCheckboxes() {
    return this.rowCheckboxTargets.filter((checkbox) => !checkbox.closest("tr").classList.contains("hidden"))
  }
}
