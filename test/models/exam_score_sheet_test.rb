require "test_helper"
require "tempfile"

class ExamScoreSheetTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  test "exports converted columns when a second full score is configured" do
    exam = exams(:exam_current)
    ExamFullScore.create!(
      exam: exam, grade: grades(:grade_7), subject: subjects(:math),
      full_score: 100, converted_full_score: 150, ranked: true
    )
    assert ExamScoreSubmission.new(
      exam: exam, student: students(:student_7_1),
      rows: { subjects(:math).id => { score: "80" } }
    ).save
    perform_enqueued_jobs only: ExamScoreRankJob

    sheet = ExamScoreSheet.new(
      exam: exam, students: [ students(:student_7_1) ],
      records: ExamRecord.where(exam: exam).includes(:exam_scores).index_by(&:student_id),
      subjects: exam.campuse.subjects.order(:code, :name)
    )

    file = Tempfile.new([ "exam-scores", ".xlsx" ])
    file.binmode
    file.write(sheet.to_xlsx)
    file.close

    xlsx = Roo::Excelx.new(file.path)
    headers = xlsx.row(3)
    row = xlsx.row(4)
    assert_includes headers, "数学折算分"
    assert_includes headers, "数学折算满分"
    assert_includes headers, "数学单科排名"
    assert_equal 80.0, row[headers.index("数学分数")]
    assert_equal 120.0, row[headers.index("数学折算分")]
    assert_equal 150.0, row[headers.index("数学折算满分")]
    assert_equal 1, row[headers.index("数学单科排名")]
  ensure
    file&.unlink
  end
end
