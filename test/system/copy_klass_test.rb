require "application_system_test_case"

class CopyKlassTest < ApplicationSystemTestCase
  test "复制时只加入预留已缴费的学员" do
    sign_in
    source = semester_klasses(:sk_math_2)
    paid_student = students(:student_7_1)
    unpaid_student = students(:student_7_2)
    KlassStudent.create!(semester_klass: source, student: unpaid_student, status: "in")
    [ [ paid_student, true ], [ unpaid_student, false ] ].each do |student, paid|
      Reservation.create!(
        student:, semester: semesters(:semester_next), subject: source.subject,
        grade: source.grade, genre: source.genre, paid:,
        source_semester: source.semester, source_semester_klass: source
      )
    end

    visit admin_semester_klass_path(source)
    find("label[for='drawer-klass-copy']").click

    drawer = find("#drawer-klass-copy", visible: :all).ancestor(".drawer-end")
    within(drawer) do
      assert_text "全部登记预留学员（2 人）"
      assert_text "仅预留已缴费（1 人）"
      choose "student_scope_paid"
      find("input[type=submit]").click
    end

    assert_text "复制成功"
    copy = SemesterKlass.order(:id).last
    assert_equal semesters(:semester_next).id, copy.semester_id
    assert copy.klass_students.exists?(student: paid_student)
    assert_not copy.klass_students.exists?(student: unpaid_student)
  end

  test "从当前班级复制到下学期并回到原班级" do
    sign_in
    source = semester_klasses(:sk_math_2)
    [ students(:student_7_1), students(:student_7_2) ].each do |student|
      Reservation.create!(
        student:, semester: semesters(:semester_next), subject: source.subject,
        grade: source.grade, genre: source.genre,
        source_semester: source.semester, source_semester_klass: source
      )
    end

    visit admin_semester_klass_path(source)
    find("label[for='drawer-klass-copy']").click

    drawer = find("#drawer-klass-copy", visible: :all).ancestor(".drawer-end")
    within(drawer) do
      assert_text source.semester.name
      assert_field "班级序号", with: source.seq.to_s
      find("input[type=submit]").click
    end

    assert_text "复制成功"
    assert_current_path admin_semester_klass_path(source)
    copy = SemesterKlass.order(:id).last
    assert_equal semesters(:semester_next).id, copy.semester_id
    assert copy.klass_students.exists?(student: students(:student_7_1))
    assert copy.klass_students.exists?(student: students(:student_7_2))
  end
end
