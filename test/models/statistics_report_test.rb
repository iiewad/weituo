require "test_helper"

class StatisticsReportTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @campuse.update!(reserve_min_attendances: 0)
    @source = semesters(:semester_current)
    @target = semesters(:semester_next)
    @grade = grades(:grade_7)
  end

  test "base and reserve follow the statistical semester while categories follow the next semester" do
    current_eng = create_klass(@source, subjects(:eng), teachers(:eng_teacher_1), seq: 11)
    target_math = create_klass(@target, subjects(:math), teachers(:math_teacher_1), seq: 10)

    # 统计学期在班：7_1(数学)、7_3(数学)、7_5(英语)
    students(:student_7_3).join_klass(semester_klasses(:sk_math_2))
    students(:student_7_5).join_klass(semester_klasses(:sk_eng_1))
    students(:student_7_5).join_klass(current_eng)
    # 下一学期在班：7_1、7_3（构成预留）；7_2 只在下学期不计入基数
    students(:student_7_1).join_klass(target_math)
    students(:student_7_3).join_klass(target_math)
    students(:student_7_2).join_klass(target_math)

    report = StatisticsReport.new(campuse: @campuse, semester: @source, grade_ids: [ @grade.id ])

    assert_equal @target, report.target_semester
    assert_equal 3, report.base_count
    assert_equal 2, report.reserve_count
    assert_in_delta 2.0 / 3, report.reserve_rate, 0.0001
    assert_equal 2, report.reserved_person_count
    assert_equal 3, report.semester_active_count

    math_row = report.subject_rows.find { |row| row.subject.name == "数学" }
    assert_equal 2, math_row.base_count
    assert_equal 2, math_row.reserve_count
    eng_row = report.subject_rows.find { |row| row.subject.name == "英语" }
    assert_equal 1, eng_row.base_count
    assert_equal 0, eng_row.reserve_count

    genre = report.genre_rows.first
    assert_equal 3, genre.base_count
    assert_equal 2, genre.reserve_count

    # 新增分类看下一学期（暑续秋看秋季新增）
    assert_equal @target, report.classification_semester
    assert_equal 1, report.new_total_count
    assert_equal [ students(:student_7_2).identity_label ],
      report.detail_entries("new").map { |detail| detail.entry.name }
    assert_empty report.detail_entries("expand")
    assert_empty report.detail_entries("return")

    grade_row = report.grade_rows.first
    assert_equal 3, grade_row.base_count
    assert_equal 2, grade_row.reserve_count
    assert_equal 1, grade_row.new_count
    assert_equal 1, grade_row.new_total_count
    assert_equal 3, grade_row.active_count
  end

  test "categories fall back to the statistical semester without a next semester" do
    target_math = create_klass(@target, subjects(:math), teachers(:math_teacher_1), seq: 10)

    students(:student_7_1).join_klass(target_math) # 延续
    students(:student_7_2).join_klass(target_math) # 纯新
    students(:student_7_4).join_klass(semester_klasses(:sk_math_1)) # 上学期有
    students(:student_7_4).join_klass(target_math) # 统计学期回归 → 回流

    report = StatisticsReport.new(campuse: @campuse, semester: @target, grade_ids: [ @grade.id ])

    assert_nil report.target_semester
    assert_equal @target, report.classification_semester
    assert_equal 3, report.base_count
    assert_equal 0, report.reserve_count
    assert_equal 2, report.new_total_count
    assert_equal 3, report.semester_active_count

    grade_row = report.grade_rows.first
    assert_equal 1, grade_row.new_count
    assert_equal 0, grade_row.expand_count
    assert_equal 1, grade_row.return_count
    assert_equal 3, grade_row.active_count

    assert_equal [ students(:student_7_2).identity_label ],
      report.detail_entries("new").map { |detail| detail.entry.name }
    assert_equal [ students(:student_7_4).identity_label ],
      report.detail_entries("return").map { |detail| detail.entry.name }
  end

  test "subject and grade totals count a student once across classes of the same subject" do
    other_math = create_klass(@source, subjects(:math), teachers(:math_teacher_1), seq: 12)
    # 同一学期同一科目的一期 / 二期：同一学员两个班都报，基数只算一次
    students(:student_7_1).join_klass(semester_klasses(:sk_math_2))
    students(:student_7_1).join_klass(other_math)
    students(:student_7_3).join_klass(semester_klasses(:sk_math_2))

    report = StatisticsReport.new(campuse: @campuse, semester: @source, grade_ids: [ @grade.id ])

    math_row = report.subject_rows.find { |row| row.subject.name == "数学" }
    # fixtures 还有 sk_math_3（无学员），班级数按班级计，基数按人-科去重
    assert_equal 3, math_row.class_count
    assert_equal 2, math_row.base_count
    assert_equal 2, report.base_count
    assert_equal 2, report.grade_rows.first.base_count

    genre_row = report.genre_rows.find { |row| row.genre == "提高班" }
    assert_equal 2, genre_row.base_count
  end

  test "overview reserve follows the campus attendance threshold" do
    @campuse.update!(reserve_min_attendances: 2)
    target_math = create_klass(@target, subjects(:math), teachers(:math_teacher_1), seq: 10)
    student = students(:student_7_1)
    student.join_klass(target_math)
    target_math.courses.order(:seq).first.start!

    report = -> { StatisticsReport.new(campuse: @campuse, semester: @source, grade_ids: [ @grade.id ]) }
    assert_equal 1, report.call.base_count
    assert_equal 0, report.call.reserve_count

    @campuse.update!(reserve_min_attendances: 1)
    assert_equal 1, report.call.reserve_count
  end

  test "base and reserve count person-subject pairs while new classifications count people" do
    current_eng = create_klass(@source, subjects(:eng), teachers(:eng_teacher_1), seq: 11)
    target_math = create_klass(@target, subjects(:math), teachers(:math_teacher_1), seq: 10)
    target_eng = create_klass(@target, subjects(:eng), teachers(:eng_teacher_1), seq: 11)
    student = students(:student_7_1)
    student.join_klass(current_eng)
    student.join_klass(target_math)
    student.join_klass(target_eng)

    report = StatisticsReport.new(campuse: @campuse, semester: @source, grade_ids: [ @grade.id ])

    # 同一学员报数学 + 英语：基数 / 预留按科次各算 2，预留总人数按人算 1
    assert_equal 2, report.base_count
    assert_equal 2, report.reserve_count
    assert_equal 1, report.reserved_person_count
    assert_equal 2, report.genre_rows.first.base_count
    assert_equal 2, report.grade_rows.first.base_count
    # 占当季比例的分母是分类学期（秋季）在读人数，不是统计学期的科次
    assert_equal 1, report.semester_active_count
    # 新增按人数去重：该学员有历史学期，不计入纯新
    assert_equal 0, report.new_total_count
  end

  test "approved student exclusions reduce base reserve and active counts" do
    target_math = create_klass(@target, subjects(:math), teachers(:math_teacher_1), seq: 10)
    excluded = students(:student_7_1)
    excluded.join_klass(target_math)

    before = StatisticsReport.new(campuse: @campuse, semester: @source, grade_ids: [ @grade.id ]).summary

    StudentExclusion.create!(
      campuse: @campuse, semester: @source, student: excluded,
      status: "approved", reason: "特殊学员",
      requested_by: users(:one), reviewed_by: users(:one), reviewed_at: Time.current
    )

    after = StatisticsReport.new(campuse: @campuse, semester: @source, grade_ids: [ @grade.id ]).summary

    assert_equal before[:base_count] - 1, after[:base_count]
    assert_equal before[:reserve_count] - 1, after[:reserve_count]
    assert_equal before[:semester_active_count] - 1, after[:semester_active_count]
  end

  test "approved exclusions only affect the statistical semester" do
    target_math = create_klass(@target, subjects(:math), teachers(:math_teacher_1), seq: 10)
    student = students(:student_7_1)
    student.join_klass(target_math)

    before = StatisticsReport.new(campuse: @campuse, semester: @source, grade_ids: [ @grade.id ]).summary
    StudentExclusion.create!(
      campuse: @campuse, semester: semesters(:semester_previous), student: student,
      status: "approved", reason: "特殊学员",
      requested_by: users(:one), reviewed_by: users(:one), reviewed_at: Time.current
    )
    after = StatisticsReport.new(campuse: @campuse, semester: @source, grade_ids: [ @grade.id ]).summary

    assert_equal before[:base_count], after[:base_count]
    assert_equal before[:reserve_count], after[:reserve_count]
    assert_equal before[:semester_active_count], after[:semester_active_count]
  end

  test "statistical semester exclusions also remove students from classification counts" do
    student = students(:student_7_2)
    target_math = create_klass(@target, subjects(:math), teachers(:math_teacher_1), seq: 10)
    student.join_klass(target_math)

    before = StatisticsReport.new(campuse: @campuse, semester: @source, grade_ids: [ @grade.id ]).summary
    assert_equal 1, before[:new_total_count]

    StudentExclusion.create!(
      campuse: @campuse, semester: @source, student: student,
      status: "approved", reason: "特殊学员",
      requested_by: users(:one), reviewed_by: users(:one), reviewed_at: Time.current
    )
    after = StatisticsReport.new(campuse: @campuse, semester: @source, grade_ids: [ @grade.id ]).summary

    assert_equal 0, after[:new_total_count]
    assert_equal before[:semester_active_count] - 1, after[:semester_active_count]
  end

  private
    def create_klass(semester, subject, teacher, seq:)
      SemesterKlass.create!(
        campuse: @campuse, semester:, subject:, teacher:,
        grade: @grade, genre: "TG", seq:, times: 2
      )
    end
end
