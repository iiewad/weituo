require "test_helper"
require "tempfile"

class ExamScoreImportTest < ActiveSupport::TestCase
  setup do
    @exam = exams(:exam_current)
    @student = students(:student_7_1)
    @record = exam_records(:record_1)
    ExamFullScore.create!(
      exam: @exam, grade: grades(:grade_7), subject: subjects(:math),
      full_score: 100
    )
  end

  test "updates filled subjects and keeps the other scores" do
    @record.exam_scores.create!(subject: subjects(:eng), score: 70, full_score: 100)
    file = build_file([ "年级", "姓名", "日校", "数学分数" ], [ [ "七年级", @student.name, "三中", 95 ] ])

    result = ExamScoreImport.new(exam: @exam, file: file, students: cohort).call

    assert_equal 0, result[:created]
    assert_equal 1, result[:updated]
    assert_equal 0, result[:skipped]
    assert_empty result[:failures]
    assert_equal BigDecimal("95"), @record.reload.exam_scores.find_by(subject_id: subjects(:math).id).score
    # 表格里没有填的英语分数保留，不会被导入清空
    assert_equal BigDecimal("70"), @record.exam_scores.find_by(subject_id: subjects(:eng).id).score
  ensure
    file&.unlink
  end

  test "imports the day-school subject rank and keeps the existing one when blank" do
    file = build_file(
      [ "年级", "姓名", "数学分数", "数学日校单科排名" ],
      [ [ "七年级", @student.name, 95, 4 ] ]
    )

    result = ExamScoreImport.new(exam: @exam, file: file, students: cohort).call

    assert_equal 1, result[:updated]
    score = @record.reload.exam_scores.find_by(subject_id: subjects(:math).id)
    assert_equal BigDecimal("95"), score.score
    assert_equal 4, score.subject_rank

    blank = build_file(
      [ "年级", "姓名", "数学分数", "数学日校单科排名" ],
      [ [ "七年级", @student.name, 96, nil ] ]
    )
    ExamScoreImport.new(exam: @exam, file: blank, students: cohort).call

    score = @record.reload.exam_scores.find_by(subject_id: subjects(:math).id)
    assert_equal BigDecimal("96"), score.score
    assert_equal 4, score.subject_rank
  ensure
    file&.unlink
    blank&.unlink
  end

  test "creates a record for a student without scores" do
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_2), student: students(:student_7_2), status: "in")
    file = build_file([ "年级", "姓名", "数学分数" ], [ [ "七年级", students(:student_7_2).name, 80 ] ])

    result = ExamScoreImport.new(exam: @exam, file: file, students: cohort).call

    assert_equal 1, result[:created]
    assert_equal BigDecimal("80"), ExamRecord.find_by(exam: @exam, student: students(:student_7_2))
      .exam_scores.find_by(subject_id: subjects(:math).id).score
  ensure
    file&.unlink
  end

  test "skips rows that cannot be matched and reports the reason" do
    file = build_file([ "年级", "姓名", "数学分数" ], [ [ "七年级", "查无此人", 80 ] ])

    result = ExamScoreImport.new(exam: @exam, file: file, students: cohort).call

    assert_equal 0, result[:created]
    assert_equal 0, result[:updated]
    assert_equal 1, result[:skipped]
    assert_includes result[:failures].first, "第 2 行"
    assert_includes result[:failures].first, "名单中没有匹配的学员"
  ensure
    file&.unlink
  end

  test "rejects a score above the configured full score" do
    file = build_file([ "年级", "姓名", "数学分数" ], [ [ "七年级", @student.name, 120 ] ])

    result = ExamScoreImport.new(exam: @exam, file: file, students: cohort).call

    assert_equal 0, result[:updated]
    assert_equal 1, result[:skipped]
    assert_includes result[:failures].first, "分数不能大于满分"
    assert_equal BigDecimal("88"), @record.reload.exam_scores.find_by(subject_id: subjects(:math).id).score
  ensure
    file&.unlink
  end

  test "skips subjects not configured for the student's grade" do
    file = build_file([ "年级", "姓名", "英语分数" ], [ [ "七年级", @student.name, 90 ] ])

    result = ExamScoreImport.new(exam: @exam, file: file, students: cohort).call

    assert_equal 0, result[:updated]
    assert_equal 1, result[:skipped]
    assert_includes result[:failures].first, "未在本年级的收集配置中"
  ensure
    file&.unlink
  end

  test "uses the configured full score even when a legacy full score column is present" do
    file = build_file(
      [ "年级", "姓名", "数学分数", "数学满分" ],
      [ [ "七年级", @student.name, 90, 150 ] ]
    )

    result = ExamScoreImport.new(exam: @exam, file: file, students: cohort).call

    assert_equal 1, result[:updated]
    score = @record.reload.exam_scores.find_by(subject_id: subjects(:math).id)
    assert_equal BigDecimal("90"), score.score
    assert_equal BigDecimal("100"), score.full_score
  ensure
    file&.unlink
  end

  private
    def cohort
      @exam.cohort.includes(:grade, :day_school).to_a
    end

    def build_file(headers, rows)
      package = Axlsx::Package.new
      package.workbook.add_worksheet(name: "成绩导入") do |sheet|
        sheet.add_row(headers)
        rows.each { |row| sheet.add_row(row) }
      end

      @file = Tempfile.new([ "exam-score-import", ".xlsx" ])
      @file.binmode
      @file.write(package.to_stream.read)
      @file.close
      @file
    end
end
