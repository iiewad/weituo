import { Controller } from "@hotwired/stimulus"

const FORM_FRAME_ID = "communication-form-frame"
const MAIN_PANE_ID = "communication-main-pane"
const STREAM_TARGET_IDS = [
  "communication-workspace-flash",
  "communication-overview-summary",
  MAIN_PANE_ID,
  FORM_FRAME_ID,
  "communication-record-type-field"
]

// Connects to data-controller="communication-workspace"
// 沟通工作台交互：草稿保护、编辑态定位与高亮、提交状态、快捷键与独立页面 URL 同步。
export default class extends Controller {
  static values = { embedded: Boolean }

  connect() {
    this.dirty = false
    this.currentForm = null
    this.lastEditingNoteId = null
    this.submitting = false
    this.submitButton = null
    this.submitButtonState = null
    this.syncScheduled = false
    this.focusTimers = new WeakMap()

    this.handleInput = (event) => this.input(event)
    this.handleKeydown = (event) => this.keydown(event)
    this.handleClick = (event) => this.click(event)
    this.handleSubmitStart = (event) => this.submitStart(event)
    this.handleSubmitEnd = (event) => this.submitEnd(event)
    this.handleFrameLoad = (event) => this.frameLoad(event)
    this.handleBeforeStreamRender = (event) => this.beforeStreamRender(event)
    this.handleBeforeClose = (event) => this.beforeClose(event)
    this.handleBeforeOpen = (event) => this.beforeOpen(event)

    this.element.addEventListener("input", this.handleInput)
    this.element.addEventListener("change", this.handleInput)
    this.element.addEventListener("keydown", this.handleKeydown)
    this.element.addEventListener("click", this.handleClick, true)
    document.addEventListener("turbo:submit-start", this.handleSubmitStart)
    document.addEventListener("turbo:submit-end", this.handleSubmitEnd)
    document.addEventListener("turbo:frame-load", this.handleFrameLoad)
    document.addEventListener("turbo:before-stream-render", this.handleBeforeStreamRender)
    document.addEventListener("communication-drawer:before-close", this.handleBeforeClose)
    document.addEventListener("communication-drawer:before-open", this.handleBeforeOpen)

    this.syncWorkspaceState()
  }

  disconnect() {
    this.element.removeEventListener("input", this.handleInput)
    this.element.removeEventListener("change", this.handleInput)
    this.element.removeEventListener("keydown", this.handleKeydown)
    this.element.removeEventListener("click", this.handleClick, true)
    document.removeEventListener("turbo:submit-start", this.handleSubmitStart)
    document.removeEventListener("turbo:submit-end", this.handleSubmitEnd)
    document.removeEventListener("turbo:frame-load", this.handleFrameLoad)
    document.removeEventListener("turbo:before-stream-render", this.handleBeforeStreamRender)
    document.removeEventListener("communication-drawer:before-close", this.handleBeforeClose)
    document.removeEventListener("communication-drawer:before-open", this.handleBeforeOpen)
  }

  focusForm() {
    const section = this.element.querySelector("#communication-form")
    const form = section?.querySelector("form")
    if (!section || !form) return
    section.scrollIntoView({ block: "start" })
    const target = form.querySelector("textarea[name='communication_note[student_issue]']") ||
      form.querySelector("textarea, input:not([type='hidden']), select")
    if (target) requestAnimationFrame(() => target.focus({ preventScroll: true }))
  }

  input(event) {
    const target = event.target
    if (!(target instanceof HTMLElement)) return
    const form = target.closest("#communication-form form")
    if (!form) return

    this.setDirty(true)
    if (target.matches("textarea")) this.autoGrow(target)
    if (target.matches("input[type='radio'][name='communication_note[intention]']")) {
      this.syncIntentionFeedback(form)
    }
  }

  keydown(event) {
    if (!(event.metaKey || event.ctrlKey) || event.key !== "Enter" || event.isComposing) return
    const target = event.target
    if (!(target instanceof HTMLElement) || !target.closest("#communication-form form")) return
    event.preventDefault()
    if (!this.submitting) target.closest("form")?.requestSubmit()
  }

  click(event) {
    const target = event.target
    if (!(target instanceof HTMLElement)) return
    const link = target.closest("a")
    if (!link || !this.element.contains(link)) return

    if (this.switchesForm(link) && this.dirty) {
      if (!window.confirm("当前有未保存的修改，确定放弃并切换吗？")) {
        event.preventDefault()
        event.stopPropagation()
        return
      }
      this.setDirty(false)
    }

    if (!this.embeddedValue && link.matches("a[data-turbo-stream='true']") && link.closest(`#${MAIN_PANE_ID}`)) {
      window.history.replaceState(window.history.state, "", link.href)
    }
  }

  submitStart(event) {
    const form = event.target
    if (!this.isCommunicationForm(form)) return
    this.submitting = true
    const submitter = event.detail?.formSubmission?.submitter || form.querySelector("input[type='submit'], button[type='submit']")
    if (!submitter) return

    this.submitButton = submitter
    this.submitButtonState = submitter.tagName === "INPUT" ? { value: submitter.value } : { html: submitter.innerHTML }
    submitter.disabled = true
    submitter.setAttribute("aria-busy", "true")
    if (submitter.tagName === "INPUT") {
      submitter.value = "保存中…"
    } else {
      submitter.textContent = "保存中…"
    }
  }

  submitEnd(event) {
    if (!this.isCommunicationForm(event.target)) return
    this.submitting = false
    this.restoreSubmitButton()
    if (event.detail?.success) this.setDirty(false)
    this.scheduleSync()
  }

  frameLoad(event) {
    const frame = event.target
    if (!(frame instanceof HTMLElement)) return
    if (frame.id !== FORM_FRAME_ID && frame.id !== "communication-workspace-frame") return
    this.submitting = false
    this.restoreSubmitButton()
    this.scheduleSync()
  }

  beforeStreamRender(event) {
    const stream = event.detail?.newStream
    if (!stream || !STREAM_TARGET_IDS.includes(stream.getAttribute("target"))) return
    const render = event.detail.render
    if (typeof render !== "function") return

    event.detail.render = async (newStream) => {
      await render(newStream)
      this.scheduleSync()
    }
  }

  beforeClose(event) {
    if (!this.dirty) return
    if (!window.confirm("当前沟通记录尚未保存，确定关闭吗？")) {
      event.preventDefault()
      return
    }
    this.setDirty(false)
  }

  beforeOpen(event) {
    if (!this.dirty) return
    if (!window.confirm("当前沟通记录尚未保存，确定切换到其他学员吗？")) {
      event.preventDefault()
      return
    }
    this.setDirty(false)
  }

  scheduleSync() {
    if (this.syncScheduled) return
    this.syncScheduled = true
    requestAnimationFrame(() => {
      this.syncScheduled = false
      this.syncWorkspaceState()
    })
  }

  syncWorkspaceState() {
    const frame = this.element.querySelector(`#${FORM_FRAME_ID}`)
    const form = frame?.querySelector("#communication-form form")
    if (form !== this.currentForm) {
      this.currentForm = form
      this.submitting = false
      this.restoreSubmitButton()
      if (form) {
        this.autoGrowTextareas(form)
        this.syncIntentionFeedback(form)
        const hasErrors = !!frame.querySelector(".alert-error")
        this.setDirty(hasErrors && this.formHasContent(form))
      } else {
        this.setDirty(false)
      }
    } else if (form) {
      this.autoGrowTextareas(form)
      this.syncIntentionFeedback(form)
    }

    const editingElement = frame?.querySelector("[data-editing-note-id]")
    const editingId = editingElement?.getAttribute("data-editing-note-id") || null
    this.applyEditingHighlight(editingId)
    if (editingId && editingId !== this.lastEditingNoteId) {
      this.lastEditingNoteId = editingId
      this.scrollToEditingPanel(frame)
    } else if (!editingId) {
      this.lastEditingNoteId = null
    }

    this.updateDirtyBadge()
    this.scrollToFocusNote()
  }

  scrollToFocusNote() {
    const note = this.element.querySelector(`#${MAIN_PANE_ID} [data-focus-note]`)
    if (!note) return
    note.removeAttribute("data-focus-note")
    note.classList.add("wt-note-focus")
    note.scrollIntoView({ block: "center" })

    const previousTimer = this.focusTimers.get(note)
    if (previousTimer) window.clearTimeout(previousTimer)
    this.focusTimers.set(note, window.setTimeout(() => note.classList.remove("wt-note-focus"), 1800))
  }

  scrollToEditingPanel(frame) {
    frame.scrollIntoView({ block: "start" })
    const banner = frame.querySelector("[data-editing-banner]")
    if (banner) requestAnimationFrame(() => banner.focus({ preventScroll: true }))
  }

  applyEditingHighlight(editingId) {
    this.element.querySelectorAll(`#${MAIN_PANE_ID} li.wt-note-editing`).forEach((note) => {
      note.classList.remove("wt-note-editing")
    })
    if (!editingId) return

    const note = this.element.querySelector(`#${MAIN_PANE_ID} li#note-${CSS.escape(String(editingId))}`)
    if (note) note.classList.add("wt-note-editing")
  }

  autoGrowTextareas(scope) {
    scope.querySelectorAll("textarea").forEach((textarea) => this.autoGrow(textarea))
  }

  syncIntentionFeedback(form) {
    const wrapper = form.querySelector("[data-intention-feedback]")
    if (!wrapper) return
    const notInterested = form.querySelector("input[name='communication_note[intention]'][value='not_interested']")?.checked === true
    wrapper.classList.toggle("hidden", !notInterested)
    const textarea = wrapper.querySelector("textarea")
    if (!textarea) return
    textarea.required = notInterested
    if (notInterested) this.autoGrow(textarea)
  }

  autoGrow(textarea) {
    textarea.style.height = "auto"
    const nextHeight = Math.min(Math.max(textarea.scrollHeight, 76), 320)
    textarea.style.height = `${nextHeight}px`
    textarea.style.overflowY = textarea.scrollHeight > 320 ? "auto" : "hidden"
  }

  setDirty(value) {
    this.dirty = value
    this.updateDirtyBadge()
  }

  updateDirtyBadge() {
    const badge = this.element.querySelector("[data-communication-workspace-dirty-badge]")
    if (badge) badge.classList.toggle("hidden", !this.dirty)
  }

  restoreSubmitButton() {
    const button = this.submitButton
    const state = this.submitButtonState
    this.submitButton = null
    this.submitButtonState = null
    if (!button || !state) return

    button.disabled = false
    button.removeAttribute("aria-busy")
    if (button.tagName === "INPUT") {
      button.value = state.value
    } else {
      button.innerHTML = state.html
    }
  }

  switchesForm(link) {
    return link.getAttribute("data-turbo-frame") === FORM_FRAME_ID
  }

  isCommunicationForm(form) {
    return form instanceof HTMLElement && form.matches("#communication-form form")
  }

  formHasContent(form) {
    return Array.from(form.querySelectorAll("textarea")).some((textarea) => textarea.value.trim() !== "")
  }
}
