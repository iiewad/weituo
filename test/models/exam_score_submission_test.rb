require "test_helper"

class ExamScoreSubmissionTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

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
      total_score: "178.5", grade_rank: "12"
    )

    assert submission.save, submission.errors.join("；")
    record = submission.record
    assert_equal 2, record.exam_scores.count
    assert_equal BigDecimal("178.5"), record.total_score
    assert_equal 7, record.grade_id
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

  test "total score must be a number" do
    submission = build_submission(rows: { 1 => { score: "80", full_score: "100" } }, total_score: "缺考")

    assert_not submission.save
    assert_includes submission.errors, "总分必须是数字"
  end

  test "total score cannot be negative" do
    submission = build_submission(rows: { 1 => { score: "80", full_score: "100" } }, total_score: "-1")

    assert_not submission.save
    assert_includes submission.errors, "总分不能为负数"
  end

  test "rank must be a positive integer" do
    submission = build_submission(rows: { 1 => { score: "80", full_score: "100" } }, grade_rank: "0")

    assert_not submission.save
    assert_includes submission.errors, "年级排名必须是正整数"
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

  test "uses the configured full score and ignores the submitted one" do
    ExamFullScore.create!(exam: @exam, grade: grades(:grade_7), subject: subjects(:math), full_score: 120)

    submission = build_submission(rows: { 1 => { score: "110", full_score: "90" } })

    assert submission.save, submission.errors.join("；")
    assert_equal BigDecimal("120"), submission.record.exam_scores.first.full_score
  end

  test "only requires a score once a default full score is configured" do
    ExamFullScore.create!(exam: @exam, grade: grades(:grade_7), subject: subjects(:math), full_score: 100)

    submission = build_submission(rows: { 1 => { score: "88", full_score: "" } })

    assert submission.save, submission.errors.join("；")
    assert_equal BigDecimal("88"), submission.record.exam_scores.first.score
  end

  test "skips subjects without a configured full score when defaults exist" do
    ExamFullScore.create!(exam: @exam, grade: grades(:grade_7), subject: subjects(:math), full_score: 100)

    submission = build_submission(rows: { 2 => { score: "88", full_score: "100" } })

    assert_not submission.save
    assert_includes submission.errors, "请至少填写一科成绩"
  end

  test "uses the snapshot grade for the default full score after promotion" do
    ExamFullScore.create!(exam: @exam, grade: grades(:grade_7), subject: subjects(:math), full_score: 100)
    ExamFullScore.create!(exam: @exam, grade: grades(:grade_8), subject: subjects(:math), full_score: 150)
    assert build_submission(rows: { 1 => { score: "80", full_score: "100" } }).save

    @student.update!(grade_id: grades(:grade_8).id)
    submission = build_submission(rows: { 1 => { score: "90" } })

    assert submission.save, submission.errors.join("；")
    assert_equal BigDecimal("100"), submission.record.exam_scores.first.full_score
  end

  test "converts the score into the second full score" do
    ExamFullScore.create!(
      exam: @exam, grade: grades(:grade_7), subject: subjects(:math),
      full_score: 100, converted_full_score: 150
    )

    submission = build_submission(rows: { 1 => { score: "80" } })

    assert submission.save, submission.errors.join("；")
    row = submission.record.exam_scores.first
    assert_equal BigDecimal("120"), row.converted_score
    assert_equal BigDecimal("150"), row.converted_full_score
  end

  test "rounds the converted score to two decimals" do
    ExamFullScore.create!(
      exam: @exam, grade: grades(:grade_7), subject: subjects(:math),
      full_score: 110, converted_full_score: 150
    )

    submission = build_submission(rows: { 1 => { score: "87" } })

    assert submission.save, submission.errors.join("；")
    assert_equal BigDecimal("118.64"), submission.record.exam_scores.first.converted_score
  end

  test "leaves the converted score empty without a second full score" do
    ExamFullScore.create!(exam: @exam, grade: grades(:grade_7), subject: subjects(:math), full_score: 100)

    submission = build_submission(rows: { 1 => { score: "80" } })

    assert submission.save, submission.errors.join("；")
    assert_nil submission.record.exam_scores.first.converted_score
  end

  test "rejects a stale lock token without touching the record" do
    assert build_submission(rows: { 1 => { score: "80", full_score: "100" } }).save
    record = ExamRecord.find_by!(exam: @exam, student: @student)
    token = record.updated_at.iso8601(6)
    record.update_columns(updated_at: record.updated_at + 1.second)

    submission = build_submission(rows: { 1 => { score: "90", full_score: "100" } }, lock_token: token)

    assert_not submission.save
    assert_includes submission.errors, "该学员成绩刚被其他人修改，请刷新后重试"
    assert_equal BigDecimal("80"), record.reload.exam_scores.find_by(subject_id: 1).score
  end

  test "accepts a matching lock token" do
    assert build_submission(rows: { 1 => { score: "80", full_score: "100" } }).save
    record = ExamRecord.find_by!(exam: @exam, student: @student)
    token = record.updated_at.iso8601(6)

    submission = build_submission(rows: { 1 => { score: "90", full_score: "100" } }, lock_token: token)

    assert submission.save, submission.errors.join("；")
    assert_equal BigDecimal("90"), record.reload.exam_scores.find_by(subject_id: 1).score
  end

  test "bumps the record version on every save" do
    assert build_submission(rows: { 1 => { score: "80", full_score: "100" } }).save
    record = ExamRecord.find_by!(exam: @exam, student: @student)
    stale_time = 1.minute.ago
    record.update_columns(updated_at: stale_time)

    assert build_submission(rows: { 1 => { score: "85", full_score: "100" } }).save

    assert_operator record.reload.updated_at, :>, stale_time
  end

  test "saves a manually entered day-school subject rank" do
    assert build_submission(rows: { 1 => { score: "80", full_score: "100", subject_rank: "5" } }).save

    assert_equal 5, ExamRecord.find_by!(exam: @exam, student: @student).exam_scores.find_by(subject_id: 1).subject_rank
  end

  test "clears the subject rank when the key is present but blank" do
    assert build_submission(rows: { 1 => { score: "80", full_score: "100", subject_rank: "5" } }).save

    assert build_submission(rows: { 1 => { score: "85", full_score: "100", subject_rank: "" } }).save

    assert_nil ExamRecord.find_by!(exam: @exam, student: @student).exam_scores.find_by(subject_id: 1).subject_rank
  end

  test "keeps the subject rank when the key is omitted" do
    assert build_submission(rows: { 1 => { score: "80", full_score: "100", subject_rank: "7" } }).save

    assert build_submission(rows: { 1 => { score: "85", full_score: "100" } }).save

    assert_equal 7, ExamRecord.find_by!(exam: @exam, student: @student).exam_scores.find_by(subject_id: 1).subject_rank
  end

  test "rejects a non positive subject rank" do
    submission = build_submission(rows: { 1 => { score: "80", full_score: "100", subject_rank: "0" } })

    assert_not submission.save
    assert_includes submission.errors, "日校单科排名必须是正整数"
  end

  test "drops recorded subjects once they no longer have a configured full score" do
    # 旧方式录入两科，配置只剩数学后重新提交，英语成绩被清掉
    assert build_submission(rows: {
      1 => { score: "80", full_score: "100" }, 2 => { score: "90", full_score: "100" }
    }).save
    ExamFullScore.create!(exam: @exam, grade: grades(:grade_7), subject: subjects(:math), full_score: 100)

    submission = build_submission(rows: { 1 => { score: "85" } })

    assert submission.save, submission.errors.join("；")
    assert_equal [ subjects(:math).id ], submission.record.exam_scores.pluck(:subject_id)
  end

  test "keeps the grade snapshot after the student is promoted" do
    build_submission(rows: { 1 => { score: "80", full_score: "100" } }).save
    @student.update!(grade_id: 8)

    submission = build_submission(rows: { 1 => { score: "90", full_score: "100" } })
    assert submission.save
    assert_equal 7, submission.record.reload.grade_id
  end

  private
    def build_submission(rows:, total_score: nil, grade_rank: nil, lock_token: nil)
      ExamScoreSubmission.new(
        exam: @exam, student: @student, rows: rows,
        total_score: total_score, grade_rank: grade_rank, lock_token: lock_token
      )
    end
end
