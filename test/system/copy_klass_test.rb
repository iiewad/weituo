require "application_system_test_case"

class CopyKlassTest < ApplicationSystemTestCase
  test "查看历史班级详情" do
    sign_in
    visit copy_admin_semester_klasses_path

    source = semester_klasses(:sk_math_1)
    row = find("tr", text: source.name)
    within(row) { find("label.btn", text: "详情").click }

    drawer = find("#drawer-cp-detail-#{source.id}", visible: :all).ancestor(".drawer-end")
    within(drawer) do
      assert_text "历史班级详情"
      assert_text "#{source.grade.name} · #{source.subject.name} · #{source.teacher.name} 老师"
      assert_text "共 16 课次"
      assert_text "7_学生1"
    end
  end

  test "复制时只加入预留已缴费的学员" do
    sign_in
    source = semester_klasses(:sk_math_1)
    paid_student = students(:student_7_1)
    unpaid_student = students(:student_7_2)
    KlassStudent.create!(semester_klass: source, student: unpaid_student, status: "in")
    [ [ paid_student, true ], [ unpaid_student, false ] ].each do |student, paid|
      Reservation.create!(
        student:, semester: semesters(:semester_current), subject: source.subject,
        grade: source.grade, genre: source.genre, paid:,
        source_semester: source.semester, source_semester_klass: source
      )
    end

    visit copy_admin_semester_klasses_path
    row = find("tr", text: source.name)
    within(row) { find("label.btn", text: "复制").click }

    drawer = find("#drawer-cp-klass-#{source.id}", visible: :all).ancestor(".drawer-end")
    within(drawer) do
      assert_text "全部登记预留学员（2 人）"
      assert_text "仅预留已缴费（1 人）"
      choose "student_scope_paid"
      find("input[type=submit]").click
    end

    assert_text "复制成功"
    copy = SemesterKlass.order(:id).last
    assert copy.klass_students.exists?(student: paid_student)
    assert_not copy.klass_students.exists?(student: unpaid_student)
  end

  test "从历史班级复制到当前学期并跳到新班级" do
    sign_in
    # student_7_1 已在当前学期的数学班（sk_math_2），同科目重复就读现在允许，复制时一并加入并提示确认；
    # student_7_2 只出现在历史班，复制后也应进入新班级
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_1), student: students(:student_7_2), status: "in")
    [ students(:student_7_1), students(:student_7_2) ].each do |student|
      Reservation.create!(
        student:, semester: semesters(:semester_current), subject: subjects(:math),
        grade: grades(:grade_7), genre: "TG",
        source_semester: semesters(:semester_previous), source_semester_klass: semester_klasses(:sk_math_1)
      )
    end

    visit root_path
    first(:link, "复制班级").click

    assert_current_path copy_admin_semester_klasses_path
    assert_text "目标学期"

    source = semester_klasses(:sk_math_1)
    row = find("tr", text: source.name)
    within(row) { find("label.btn", text: "复制").click }

    drawer = find("#drawer-cp-klass-#{source.id}", visible: :all).ancestor(".drawer-end")
    within(drawer) do
      assert_text source.semester.name
      assert_field "班级序号", with: source.seq.to_s
      find("input[type=submit]").click
    end

    assert_text "复制成功"
    assert_text "#{students(:student_7_1).name} 已在同学期同科目其他班"
    assert_current_path admin_semester_klass_path(SemesterKlass.order(:id).last)
    assert_text students(:student_7_2).name
    assert_text students(:student_7_1).name
  end
end
