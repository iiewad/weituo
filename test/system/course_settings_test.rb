require "application_system_test_case"

class CourseSettingsTest < ApplicationSystemTestCase
  test "表头可修改开课日期并顺延后续已开课课次" do
    sign_in
    sk = semester_klasses(:sk_math_2)
    first, second, third = [ 1, 2, 3 ].map { |seq| sk.courses.find_by!(seq: seq) }
    first.start!(Date.new(2026, 3, 1))
    second.start!(Date.new(2026, 3, 8))
    third.start!(Date.new(2026, 3, 15))

    visit admin_semester_klass_path(sk)

    open_course_settings(1)
    assert_selector "h2", text: "课次设置 · 第 1 课"
    assert_text "当前：未设置教室 · 未设置时段"

    set_course_date("2026-03-02")
    check_course_cascade
    set_course_interval(7)
    assert_text "第 2–3 课（共 2 次）从 03-09 起按 7 天顺延，至 03-16。"
    submit_course_settings

    assert_text "第 1 课设置已更新（开课日期 03-02，第 2–3 课按 7 天顺延（至 03-16）；教室 跟随班级默认；时段 跟随班级默认）"
    assert_selector "th[data-course-settings-seq='1'] button", text: "03-02"
    assert_selector "th[data-course-settings-seq='2'] button", text: "03-09"
    assert_selector "th[data-course-settings-seq='3'] button", text: "03-16"
    assert_equal [ Date.new(2026, 3, 2), Date.new(2026, 3, 9), Date.new(2026, 3, 16) ],
      [ first, second, third ].map { |course| course.reload.start_date }
  end

  test "不勾选顺延时只改当前课次" do
    sign_in
    sk = semester_klasses(:sk_math_2)
    first, second = [ 1, 2 ].map { |seq| sk.courses.find_by!(seq: seq) }
    first.start!(Date.new(2026, 3, 1))
    second.start!(Date.new(2026, 3, 8))

    visit admin_semester_klass_path(sk)

    open_course_settings(2)
    set_course_date("2026-03-10")
    assert_no_checked_field "course_settings_cascade"
    submit_course_settings

    assert_text "第 2 课设置已更新（开课日期 03-10；教室 跟随班级默认；时段 跟随班级默认）"
    assert_equal Date.new(2026, 3, 1), first.reload.start_date
    assert_equal Date.new(2026, 3, 10), second.reload.start_date
  end

  test "同一弹窗可同时设置未开课课次的教室与时段" do
    sign_in
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)

    visit admin_semester_klass_path(sk)

    open_course_settings(1)
    assert_selector "#course_settings_date[disabled]"
    select "A101", from: "course_settings_classroom_id"
    select "08:00-09:30", from: "course_settings_time_slot_id"
    submit_course_settings

    assert_text "第 1 课设置已更新（教室 A101；时段 08:00-09:30）"
    assert_selector "th[data-course-settings-seq='1'][data-course-settings-classroom-label='A101']"
    assert_selector "th[data-course-settings-seq='1'][data-course-settings-time-slot-label='08:00-09:30']"
    assert_equal classrooms(:one), course.reload.classroom
    assert_equal time_slots(:one), course.reload.time_slot
    assert_nil course.start_date
  end

  private
    # Selenium 按坐标点击在弹窗动画/布局变化时容易落空，这里用 DOM 事件驱动，
    # 仍然经过 Stimulus 动作与 Turbo 提交流程；等待控制器连接避免 importmap 异步加载丢事件
    def open_course_settings(seq)
      wait_for_stimulus_controller("course-settings")
      execute_script(<<~JS)
        document.querySelector("th[data-course-settings-seq='#{seq}'] button[data-action='course-settings#open']").click()
      JS
      assert_selector "dialog#course-settings-modal[open]"
    end

    def submit_course_settings
      execute_script("document.querySelector('[data-course-settings-target=form]').requestSubmit()")
    end

    def wait_for_stimulus_controller(identifier)
      Timeout.timeout(Capybara.default_max_wait_time) do
        loop do
          connected = page.evaluate_script(<<~JS)
            (() => {
              const el = document.querySelector('[data-controller~="#{identifier}"]')
              return !!(el && window.Stimulus && window.Stimulus.getControllerForElementAndIdentifier(el, "#{identifier}"))
            })()
          JS
          break if connected

          sleep 0.05
        end
      end
    end

    # Selenium 往 date 输入框逐段输入会得到奇怪的值，直接写 value 再触发 input 更贴近原生日期选择器
    def set_course_date(value)
      execute_script(<<~JS)
        const input = document.querySelector("#course_settings_date")
        input.value = "#{value}"
        input.dispatchEvent(new Event("input", { bubbles: true }))
      JS
    end

    def check_course_cascade
      execute_script("document.querySelector('#course_settings_cascade').click()")
    end

    def set_course_interval(value)
      execute_script(<<~JS)
        const input = document.querySelector("#course_settings_interval")
        input.value = "#{value}"
        input.dispatchEvent(new Event("input", { bubbles: true }))
      JS
    end
end
