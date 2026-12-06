require "test_helper"

class StudentExamHistoryTest < ActiveSupport::TestCase
  setup do
    @student = students(:student_7_1)
    exams(:exam_current).update_columns(created_at: 1.day.ago)
    exams(:exam_previous).update_columns(created_at: 2.days.ago)
  end

  test "summarizes exams, totals and subject trends" do
    previous_record = ExamRecord.create!(
      exam: exams(:exam_previous), student: @student, grade: grades(:grade_7),
      total_score: 150, grade_rank: 20
    )
    ExamScore.create!(exam_record: previous_record, subject: subjects(:math), score: 70, full_score: 100)

    history = StudentExamHistory.new(student: @student)

    assert_equal [ exams(:exam_current), exams(:exam_previous) ], history.rows.map(&:exam)
    assert_equal BigDecimal("178.5"), history.latest_total
    assert_equal BigDecimal("178.5"), history.best_total
    assert_equal 12, history.best_grade_rank
    assert_equal [ BigDecimal("150"), BigDecimal("178.5") ], history.total_points.map(&:value)

    math = history.subject_trends.detect { |trend| trend.subject == subjects(:math) }
    assert_equal :up, math.trend
    assert_equal 2, math.points.size
    assert_equal BigDecimal("88"), math.latest_score
    assert_equal BigDecimal("100"), math.latest_full_score
  end

  test "falls back to empty history for a student without scores" do
    history = StudentExamHistory.new(student: students(:student_7_2))

    assert_empty history.rows
    assert_empty history.total_points
    assert_nil history.latest_total
    assert_nil history.best_total
  end

  test "limits history to the most recent exams" do
    history = StudentExamHistory.new(student: @student, limit: 1)

    assert_equal 1, history.rows.size
    assert_equal exams(:exam_current), history.rows.first.exam
    assert history.limited?
  end
end
