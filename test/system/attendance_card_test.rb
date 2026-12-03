require "application_system_test_case"

class AttendanceCardTest < ApplicationSystemTestCase
  test "考勤卡点击打开，再次点击或点击外部关闭" do
    sign_in
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)
    course.update!(start_date: Date.current)
    course.attendances.create!(klass_student: klass_students(:ks_2), status: "normal")

    visit admin_semester_klass_path(sk)
    trigger = find("[data-attendance-card-target='trigger']")

    assert_no_selector "[data-attendance-card-target='card']", visible: true
    trigger.click
    assert_selector "[data-attendance-card-target='card']", visible: true
    trigger.click
    assert_no_selector "[data-attendance-card-target='card']", visible: true

    trigger.click
    assert_selector "[data-attendance-card-target='card']", visible: true
    find("h1").click
    assert_no_selector "[data-attendance-card-target='card']", visible: true
  end

  test "考勤操作卡不被表格裁切并可切换状态" do
    sign_in
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)
    course.update!(start_date: Date.current)
    attendance = course.attendances.create!(klass_student: klass_students(:ks_2), status: "normal")

    visit admin_semester_klass_path(sk)
    find("[data-attendance-card-target='trigger']").click

    card = find("[data-attendance-card-target='card']")
    assert card.visible?
    within(card) do
      assert_no_button "退课"
      assert_no_button "转出"
    end

    hit = page.evaluate_script(<<~JS)
      (() => {
        const card = document.querySelector("[data-attendance-card-target='card']");
        const rect = card.getBoundingClientRect();
        const element = document.elementFromPoint(rect.left + rect.width / 2, rect.bottom - 8);
        return element && element.closest("[data-attendance-card-target='card']") ? "card" : (element ? element.className : "nil");
      })()
    JS
    assert_equal "card", hit, "卡片底部不应被表格容器裁切"

    within(card) { click_button "缺课" }

    assert_selector "[data-attendance-card-target='trigger']", text: "缺"
    assert attendance.reload.absent?
  end
end
