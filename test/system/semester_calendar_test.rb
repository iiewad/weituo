require "application_system_test_case"

class SemesterCalendarTest < ApplicationSystemTestCase
  test "维护校历条目并在班级表头显示计划日期" do
    sign_in
    semester = semesters(:semester_current)

    visit admin_semester_calendar_path(semester_id: semester.id)

    assert_text "春秋学期（周末班）"
    assert_selector "input#entries_1_saturday_date[value='2026-09-05']"
    assert_selector "input#entries_2_sunday_date[value='2026-09-20']"

    set_date("entries_4_saturday_date", "2026-10-01")
    set_date("entries_4_sunday_date", "2026-10-04")
    fill_in "entries_4_note", with: "国庆"
    click_button "保存校历"

    assert_text "校历已保存"
    assert_equal Date.new(2026, 10, 1),
      semester.semester_calendar_entries.find_by!(seq: 4, day_type: "saturday").date
    assert_equal Date.new(2026, 10, 4),
      semester.semester_calendar_entries.find_by!(seq: 4, day_type: "sunday").date
    assert_equal "国庆", semester.semester_calendar_entries.find_by!(seq: 4, day_type: "saturday").note

    sk = semester_klasses(:sk_math_2)
    visit admin_semester_klass_path(sk)

    assert_link "上课日：周六班"
    assert_selector "th[data-course-settings-seq='1'] button", text: "校历 09-05"
  end

  test "班级详情可按校历开课" do
    sign_in
    sk = semester_klasses(:sk_math_2)

    visit admin_semester_klass_path(sk)

    assert_selector "th[data-course-settings-seq='1'] button", text: "校历 09-05"
    select "第 2 课", from: "calendar_through_seq"
    click_button "按校历开课"

    assert_text "已按校历开第 1–2 课（09-05 ~ 09-12）"
    assert_equal [ Date.new(2026, 9, 5), Date.new(2026, 9, 12) ],
      [ 1, 2 ].map { |seq| sk.courses.find_by!(seq: seq).reload.start_date }
    assert_selector "th[data-course-settings-seq='1'] button", text: "09-05"
    assert_selector "th[data-course-settings-seq='2'] button", text: "09-12"
  end

  private
    # Selenium 往 date 输入框逐段输入会得到奇怪的值，直接写 value 再触发 input 更贴近原生日期选择器
    def set_date(id, value)
      execute_script(<<~JS)
        const input = document.getElementById("#{id}")
        input.value = "#{value}"
        input.dispatchEvent(new Event("input", { bubbles: true }))
      JS
    end
end
