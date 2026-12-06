require "test_helper"

class ExamScoreRankJobTest < ActiveJob::TestCase
  test "recalculates the exam ranks and ignores a deleted exam" do
    exam = exams(:exam_current)
    ExamFullScore.create!(
      exam: exam, grade: grades(:grade_7), subject: subjects(:math), full_score: 100, ranked: true
    )

    ExamScoreRankJob.perform_now(exam.id)

    assert_equal 1, exam_scores(:score_1).reload.subject_rank

    assert_nothing_raised { ExamScoreRankJob.perform_now(-1) }
  end
end
