require "application_system_test_case"

class ReservationBatchTest < ApplicationSystemTestCase
  test "预留表勾选学员后按分组批量进班" do
    sign_in
    sk = semester_klasses(:sk_math_2)
    # 学员年级与班级年级一致才可进班：先升级到目标年级
    students(:student_7_1).update!(grade: grades(:grade_8))
    students(:student_7_2).update!(grade: grades(:grade_8))
    attrs = {
      semester: semesters(:semester_next), subject: subjects(:math), grade: grades(:grade_8),
      teacher: teachers(:math_teacher_1), genre: "JY",
      source_semester: sk.semester, source_semester_klass: sk
    }
    first = Reservation.create!(student: students(:student_7_1), **attrs)
    second = Reservation.create!(student: students(:student_7_2), **attrs)

    visit admin_reservations_path(semester_id: semesters(:semester_next).id)

    find("input[data-reservation-select-target='rowCheckbox'][value='#{first.id}']").check
    find("input[data-reservation-select-target='rowCheckbox'][value='#{second.id}']").check
    click_button "批量进班"

    assert_selector "dialog#reservation-batch-enroll-modal[open]"
    assert_not find("#drawer-batch-enroll", visible: :all).checked?, "单组数据应使用弹窗而不是抽屉"

    within("#batch-enroll-content") do
      key = first.group_key_string
      assert_selector "[data-batch-group='#{key}']", text: "选中 2 人"
      assert_selector "[data-batch-group='#{key}']", text: students(:student_7_1).name
      assert_selector "[data-batch-group='#{key}']", text: students(:student_7_2).name
      assert_selector "[data-batch-group='#{key}'] select[name='groups[#{key}][grade_id]']"
      assert_selector "[data-batch-group='#{key}'] select[name='groups[#{key}][genre]']"
      assert_selector "[data-batch-group='#{key}'] select[name='groups[#{key}][phase]']"
      assert_selector "[data-batch-group='#{key}'] select[name='groups[#{key}][teacher_id]']"
      find("[data-batch-group='#{key}'] input[name='groups[#{key}][times]']").set(6)

      choose "加入已有班级"
      assert_selector "[data-reservation-select-target='joinPane']"
      assert_no_selector "[data-reservation-select-target='generatePane']"

      choose "按分组生成新班级"
      assert_selector "[data-reservation-select-target='generatePane']"
      click_button "确认进班"
    end

    assert_text "已生成 1 个班级"
    klass = SemesterKlass.where(semester: semesters(:semester_next)).order(:id).last
    assert_equal 6, klass.times
    assert_equal [ students(:student_7_1).id, students(:student_7_2).id ].sort,
                 klass.klass_students.pluck(:student_id).sort
  end

  test "勾选多个分组时批量进班使用右侧抽屉" do
    sign_in
    sk = semester_klasses(:sk_math_2)
    students(:student_7_1).update!(grade: grades(:grade_8))
    students(:student_7_2).update!(grade: grades(:grade_8))
    attrs = {
      semester: semesters(:semester_next), subject: subjects(:math), grade: grades(:grade_8),
      teacher: teachers(:math_teacher_1),
      source_semester: sk.semester, source_semester_klass: sk
    }
    first = Reservation.create!(student: students(:student_7_1), genre: "JY", **attrs)
    second = Reservation.create!(student: students(:student_7_2), genre: "TG", **attrs)
    assert_not_equal first.group_key_string, second.group_key_string

    visit admin_reservations_path(semester_id: semesters(:semester_next).id)

    find("input[data-reservation-select-target='rowCheckbox'][value='#{first.id}']").check
    find("input[data-reservation-select-target='rowCheckbox'][value='#{second.id}']").check
    click_button "批量进班"

    drawer_toggle = find("#drawer-batch-enroll", visible: :all)
    assert drawer_toggle.checked?, "多组数据应打开右侧抽屉"
    assert_no_selector "dialog#reservation-batch-enroll-modal[open]"

    within("[data-reservation-select-target='batchDrawerSlot'] #batch-enroll-content") do
      assert_selector "[data-batch-group='#{first.group_key_string}']", text: "选中 1 人"
      assert_selector "[data-batch-group='#{second.group_key_string}']", text: "选中 1 人"
      choose "加入已有班级"
      assert_selector "[data-reservation-select-target='joinPane']"
      find("button[aria-label='关闭']").click
    end

    assert_not find("#drawer-batch-enroll", visible: :all).checked?, "关闭后应收起抽屉"
  end

  test "在预留表内修改待分班预留" do
    sign_in
    sk = semester_klasses(:sk_math_2)
    reservation = Reservation.create!(
      student: students(:student_7_1), semester: semesters(:semester_next), subject: subjects(:math),
      grade: grades(:grade_8), teacher: teachers(:math_teacher_1), genre: "JY",
      source_semester: sk.semester, source_semester_klass: sk
    )

    visit admin_reservations_path(semester_id: semesters(:semester_next).id)
    find("button[data-modal-id='reservation-edit-modal-#{reservation.id}']").click
    assert_selector "dialog#reservation-edit-modal-#{reservation.id}[open]"

    within("#reservation-edit-modal-#{reservation.id}") do
      select "提高班", from: "班型"
      click_button "保存"
    end

    assert_text "已更新"
    assert_equal "TG", reservation.reload.genre
  end

  test "按名单标记缴费在弹窗中提交" do
    sign_in
    sk = semester_klasses(:sk_math_2)
    reservation = Reservation.create!(
      student: students(:student_7_1), semester: semesters(:semester_next), subject: subjects(:math),
      grade: grades(:grade_8), teacher: teachers(:math_teacher_1), genre: "JY",
      source_semester: sk.semester, source_semester_klass: sk
    )

    visit admin_reservations_path(semester_id: semesters(:semester_next).id)
    click_button "按名单标记缴费"
    assert_selector "dialog#reservation-batch-paid-modal[open]"

    within("#reservation-batch-paid-modal") do
      find("textarea[name='names']").set(students(:student_7_1).name)
      click_button "确认标记"
    end

    assert_text "已按名单标记 1 名学员为已缴费"
    assert reservation.reload.paid?
  end
end
