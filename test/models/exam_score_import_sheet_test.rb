require "test_helper"
require "tempfile"

class ExamScoreImportSheetTest < ActiveSupport::TestCase
  setup do
    @exam = exams(:exam_current)
    @student = students(:student_7_1)
    @record = exam_records(:record_1)
  end

  test "template follows the full score config and prefills recorded scores" do
    ExamFullScore.create!(
      exam: @exam, grade: grades(:grade_7), subject: subjects(:math),
      full_score: 100, converted_full_score: 150
    )
    @record.exam_scores.find_by(subject_id: subjects(:math).id).update!(subject_rank: 6)
    # 其他年级的科目不应出现在只有七年级的名单里
    ExamFullScore.create!(
      exam: @exam, grade: grades(:grade_8), subject: subjects(:eng), full_score: 120
    )

    xlsx = open_sheet
    headers = xlsx.row(1)
    assert_equal [ "年级", "姓名", "日校", "数学分数", "数学日校单科排名", "总分", "年级排名" ], headers

    row = xlsx.row(2)
    assert_equal "七年级", row[headers.index("年级")]
    assert_equal @student.name, row[headers.index("姓名")]
    assert_equal 88.0, row[headers.index("数学分数")]
    assert_equal 6, row[headers.index("数学日校单科排名")]
    assert_equal 178.5, row[headers.index("总分")]
    assert_equal 12, row[headers.index("年级排名")]

    guide_row = xlsx.sheet("填写说明").to_a.find { |row| row[1] == "数学" }
    assert_equal [ "七年级", "数学", 100.0, 150.0 ], guide_row
  ensure
    @file&.unlink
  end

  test "template has no subject columns without a config" do
    xlsx = open_sheet
    headers = xlsx.row(1)

    assert_equal [ "年级", "姓名", "日校", "总分", "年级排名" ], headers
    row = xlsx.row(2)
    assert_equal "七年级", row[headers.index("年级")]
    assert_equal @student.name, row[headers.index("姓名")]
    assert_equal 178.5, row[headers.index("总分")]
    assert_equal 12, row[headers.index("年级排名")]
    guide = xlsx.sheet("填写说明").to_a.flatten.compact
    assert(guide.any? { |line| line.include?("还没有配置收集科目") })
  ensure
    @file&.unlink
  end

  private
    def open_sheet
      sheet = ExamScoreImportSheet.new(
        exam: @exam, students: [ @student ],
        records: ExamRecord.where(exam: @exam).includes(:exam_scores).index_by(&:student_id)
      )
      @file = Tempfile.new([ "exam-score-import", ".xlsx" ])
      @file.binmode
      @file.write(sheet.to_xlsx)
      @file.close
      Roo::Excelx.new(@file.path)
    end
end
