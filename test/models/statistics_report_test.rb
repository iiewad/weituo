require "test_helper"

class StatisticsReportTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @campuse.update!(reserve_min_attendances: 0)
    @source = semesters(:semester_current)
    @target = semesters(:semester_next)
    @grade = grades(:grade_7)
  end

  test "categories use the statistical semester while reserve uses the next semester" do
    current_eng = create_klass(@source, subjects(:eng), teachers(:eng_teacher_1), seq: 11)
    target_math = create_klass(@target, subjects(:math), teachers(:math_teacher_1), seq: 10)

    # 延续：previous + current + next 数学 → 预留
    students(:student_7_1).join_klass(target_math)
    # 延续：统计学期数学，下学期仍数学 → 预留
    students(:student_7_3).join_klass(semester_klasses(:sk_math_2))
    students(:student_7_3).join_klass(target_math)
    # 统计学期有班但下学期没班：不计入基数 / 预留
    students(:student_7_5).join_klass(semester_klasses(:sk_math_1))
    students(:student_7_5).join_klass(current_eng)
    # 纯新：只在下一学期（分类学期）首次入班 → 预留
    students(:student_7_2).join_klass(target_math)

    report = StatisticsReport.new(campuse: @campuse, semester: @source, grade_ids: [ @grade.id ])

    assert_equal @target, report.target_semester
    assert_equal 3, report.base_count
    assert_equal 2, report.reserve_count
    assert_in_delta 2.0 / 3, report.reserve_rate, 0.0001
    assert_equal 2, report.reserved_person_count

    math_row = report.subject_rows.find { |row| row.subject.name == "数学" }
    assert_equal 2, math_row.class_count
    assert_equal 2, math_row.base_count
    assert_equal 2, math_row.reserve_count

    eng_row = report.subject_rows.find { |row| row.subject.name == "英语" }
    assert_equal 1, eng_row.class_count
    assert_equal 1, eng_row.base_count
    assert_equal 0, eng_row.reserve_count

    genre = report.genre_rows.first
    assert_equal "提高班", genre.genre
    assert_equal 3, genre.class_count
    assert_equal 3, genre.base_count
    assert_equal 2, genre.reserve_count

    # 新增分类看下一学期（分类学期），不是统计学期
    assert_equal @target, report.classification_semester

    grade_row = report.grade_rows.first
    assert_equal 1, grade_row.new_count
    assert_equal 0, grade_row.expand_count
    assert_equal 0, grade_row.return_count
    assert_equal 1, grade_row.new_total_count
    assert_equal 3, grade_row.active_count

    assert_equal 1, report.new_total_count
    assert_equal 3, report.semester_active_count

    assert_equal [ students(:student_7_2).identity_label ],
      report.detail_entries("new").map { |detail| detail.entry.name }
    assert_empty report.detail_entries("expand")
    assert_empty report.detail_entries("return")

    all_names = %w[new expand return].flat_map { |key|
      report.detail_entries(key).map { |detail| detail.entry.name }
    }
    assert_not_includes all_names, students(:student_7_3).identity_label
  end

  test "categories still use the statistical semester without a next semester" do
    target_math = create_klass(@target, subjects(:math), teachers(:math_teacher_1), seq: 10)

    students(:student_7_1).join_klass(target_math) # 延续
    students(:student_7_2).join_klass(target_math) # 纯新
    students(:student_7_4).join_klass(semester_klasses(:sk_math_1)) # 上学期有
    students(:student_7_4).join_klass(target_math) # 统计学期回归 → 回流

    report = StatisticsReport.new(campuse: @campuse, semester: @target, grade_ids: [ @grade.id ])

    assert_nil report.target_semester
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
    # fixtures 还有 sk_math_3（无学员），班级数按班级计，人数按学员去重
    assert_equal 3, math_row.class_count
    assert_equal 2, math_row.base_count
    assert_equal 2, report.base_count
    assert_equal 2, report.grade_rows.first.base_count

    genre_row = report.genre_rows.find { |row| row.genre == "提高班" }
    assert_equal 2, genre_row.base_count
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

  test "overview applies statistical semester exclusions to classification counts" do
    target_math = create_klass(@target, subjects(:math), teachers(:math_teacher_1), seq: 10)
    student = students(:student_7_2)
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
