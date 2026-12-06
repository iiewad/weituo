require "test_helper"

class ExamFullScoreTest < ActiveSupport::TestCase
  test "full score must be greater than zero" do
    row = ExamFullScore.new(
      exam: exams(:exam_current), grade: grades(:grade_7), subject: subjects(:math), full_score: 0
    )

    assert_not row.valid?
    assert_includes row.errors[:full_score], "must be greater than 0"
  end

  test "a grade and subject pair is unique within an exam" do
    ExamFullScore.create!(exam: exams(:exam_current), grade: grades(:grade_7), subject: subjects(:math), full_score: 100)

    duplicate = ExamFullScore.new(
      exam: exams(:exam_current), grade: grades(:grade_7), subject: subjects(:math), full_score: 120
    )

    assert_not duplicate.valid?
    assert duplicate.errors[:subject_id].any?
  end

  test "grade and subject must belong to the exam campus" do
    other_campuse = Campuse.create!(name: "第二校区", school: schools(:school_1))
    grade = Grade.create!(campuse: other_campuse, level: 7, name: "七年级")
    subject = Subject.create!(campuse: other_campuse, code: "MATH2", name: "数学")

    row = ExamFullScore.new(
      exam: exams(:exam_current), grade: grade, subject: subject, full_score: 100
    )

    assert_not row.valid?
    assert_includes row.errors[:grade_id], "不属于当前校区"
    assert_includes row.errors[:subject_id], "不属于当前校区"
  end
end
