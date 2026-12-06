require "test_helper"

class ExamScoreRanksTest < ActiveSupport::TestCase
  setup do
    @exam = exams(:exam_current)
    @grade = grades(:grade_7)
    @math = subjects(:math)
  end

  test "records ranks within the grade and ties share a rank" do
    ExamFullScore.create!(exam: @exam, grade: @grade, subject: @math, full_score: 100, ranked: true)
    first = exam_scores(:score_1)
    second = score_row(students(:student_7_2), 95)
    third = score_row(students(:student_7_3), 95)

    ExamScoreRanks.new(exam: @exam).recalculate

    assert_equal 1, second.reload.subject_rank
    assert_equal 1, third.reload.subject_rank
    assert_equal 3, first.reload.subject_rank
  end

  test "does not record ranks unless the subject is checked" do
    ExamFullScore.create!(exam: @exam, grade: @grade, subject: @math, full_score: 100)

    ExamScoreRanks.new(exam: @exam).recalculate

    assert_nil exam_scores(:score_1).reload.subject_rank
  end

  test "clears ranks when the subject is unchecked" do
    config = ExamFullScore.create!(
      exam: @exam, grade: @grade, subject: @math, full_score: 100, ranked: true
    )
    ExamScoreRanks.new(exam: @exam).recalculate
    assert_equal 1, exam_scores(:score_1).reload.subject_rank

    config.update!(ranked: false)
    ExamScoreRanks.new(exam: @exam).recalculate
    assert_nil exam_scores(:score_1).reload.subject_rank
  end

  test "ranks separately per grade and skips unchecked grades" do
    ExamFullScore.create!(exam: @exam, grade: @grade, subject: @math, full_score: 100, ranked: true)
    ExamFullScore.create!(exam: @exam, grade: grades(:grade_8), subject: @math, full_score: 100)
    grade8_row = score_row(students(:student_8_1), 90)

    ExamScoreRanks.new(exam: @exam).recalculate

    assert_equal 1, exam_scores(:score_1).reload.subject_rank
    assert_nil grade8_row.reload.subject_rank
  end

  private
    def score_row(student, score)
      record = ExamRecord.create!(exam: @exam, student: student, grade: student.grade)
      ExamScore.create!(exam_record: record, subject: @math, score: score, full_score: 100)
    end
end
