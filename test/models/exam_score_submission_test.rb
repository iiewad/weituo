require "test_helper"

class ExamScoreSubmissionTest < ActiveSupport::TestCase
  setup do
    @exam = exams(:exam_previous)
    @student = students(:student_7_1)
  end

  test "saves scores and ranks" do
    submission = build_submission(
      rows: {
        1 => { score: "88.5", full_score: "100" },
        2 => { score: "90", full_score: "120" }
      },
      class_rank: "3", grade_rank: "12"
    )

    assert submission.save, submission.errors.join("；")
    record = submission.record
    assert_equal 2, record.exam_scores.count
    assert_equal BigDecimal("178.5"), record.total_score
    assert_equal 7, record.grade_id
    assert_equal 3, record.class_rank
    assert_equal 12, record.grade_rank
  end

  test "requires score and full score together" do
    submission = build_submission(rows: { 1 => { score: "88", full_score: "" } })

    assert_not submission.save
    assert_includes submission.errors, "请填写完整分数与满分"
  end

  test "ignores subjects left completely blank" do
    submission = build_submission(rows: {
      1 => { score: "88", full_score: "100" },
      2 => { score: "", full_score: "" }
    })

    assert submission.save, submission.errors.join("；")
    assert_equal [ 1 ], submission.record.exam_scores.pluck(:subject_id)
  end

  test "requires at least one subject" do
    submission = build_submission(rows: { 1 => { score: "", full_score: "" } })

    assert_not submission.save
    assert_includes submission.errors, "请至少填写一科成绩"
  end

  test "score cannot exceed full score" do
    submission = build_submission(rows: { 1 => { score: "101", full_score: "100" } })

    assert_not submission.save
    assert_includes submission.errors, "分数不能大于满分"
  end

  test "score and full score must be numbers" do
    submission = build_submission(rows: { 1 => { score: "缺考", full_score: "100" } })

    assert_not submission.save
    assert_includes submission.errors, "分数与满分必须是数字"
  end

  test "rank must be a positive integer" do
    submission = build_submission(rows: { 1 => { score: "80", full_score: "100" } }, class_rank: "0")

    assert_not submission.save
    assert_includes submission.errors, "班级排名必须是正整数"
  end

  test "resubmitting overwrites scores and removes cleared subjects" do
    build_submission(rows: {
      1 => { score: "80", full_score: "100" },
      2 => { score: "90", full_score: "100" }
    }).save

    submission = build_submission(rows: { 1 => { score: "85", full_score: "100" } })
    assert submission.save

    record = submission.record
    assert_equal 1, record.exam_scores.count
    assert_equal BigDecimal("85"), record.exam_scores.first.score
  end

  test "keeps the grade snapshot after the student is promoted" do
    build_submission(rows: { 1 => { score: "80", full_score: "100" } }).save
    @student.update!(grade_id: 8)

    submission = build_submission(rows: { 1 => { score: "90", full_score: "100" } })
    assert submission.save
    assert_equal 7, submission.record.reload.grade_id
  end

  private
    def build_submission(rows:, class_rank: nil, grade_rank: nil)
      ExamScoreSubmission.new(
        exam: @exam, student: @student, rows: rows,
        class_rank: class_rank, grade_rank: grade_rank
      )
    end
end
