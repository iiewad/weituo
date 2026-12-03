require "test_helper"

class ExamTest < ActiveSupport::TestCase
  test "activating an exam clears the previous current exam in the same campus" do
    exam = exams(:exam_previous)

    exam.activate!

    assert exam.reload.current?
    assert_not exams(:exam_current).reload.current?
    assert_equal exam, Exam.current(campuses(:campuse_1).id)
  end

  test "deleting the current exam leaves the campus without a current exam" do
    exams(:exam_current).destroy!

    assert_nil Exam.current(campuses(:campuse_1).id)
  end

  test "name is unique within a campus and semester" do
    duplicate = Exam.new(
      campuse: campuses(:campuse_1),
      semester: semesters(:semester_current),
      name: exams(:exam_current).name
    )

    assert_not duplicate.valid?
    assert duplicate.errors[:name].any?
  end

  test "the same name can be used in another semester" do
    exam = Exam.new(
      campuse: campuses(:campuse_1),
      semester: semesters(:semester_previous),
      name: exams(:exam_current).name
    )

    assert exam.valid?
  end

  test "semester must belong to the same campus" do
    other_campuse = Campuse.create!(name: "第二校区", school: schools(:school_1))
    exam = Exam.new(campuse: other_campuse, semester: semesters(:semester_current), name: "跨校区考试")

    assert_not exam.valid?
    assert_includes exam.errors[:semester_id], "与校区不一致"
  end

  test "cohort only includes in-class students of the exam semester" do
    cohort_ids = exams(:exam_current).cohort.pluck(:id)

    assert_includes cohort_ids, students(:student_7_1).id
    assert_not_includes cohort_ids, students(:student_7_2).id
  end

  test "cohort keeps a student who submitted then quit" do
    KlassStudent.find_by!(student_id: students(:student_7_1).id, semester_klass_id: semester_klasses(:sk_math_2).id)
      .update!(status: "out")

    assert_includes exams(:exam_current).cohort.pluck(:id), students(:student_7_1).id
  end
end
