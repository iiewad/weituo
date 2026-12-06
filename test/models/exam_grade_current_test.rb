require "test_helper"

class ExamGradeCurrentTest < ActiveSupport::TestCase
  test "one current exam per campus and grade" do
    duplicate = ExamGradeCurrent.new(
      campuse: campuses(:campuse_1), grade: grades(:grade_7), exam: exams(:exam_previous)
    )

    assert_not duplicate.valid?
    assert duplicate.errors[:grade_id].any?
  end

  test "the exam must cover the grade" do
    exam = Exam.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      name: "七年级月考", grade_ids: [ grades(:grade_7).id ]
    )

    row = ExamGradeCurrent.new(
      campuse: campuses(:campuse_1), grade: grades(:grade_8), exam: exam
    )

    assert_not row.valid?
    assert_includes row.errors[:grade_id], "不在考试覆盖的年级里"
  end
end
