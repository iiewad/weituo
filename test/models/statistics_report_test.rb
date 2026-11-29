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

    # 延续：previous + current 数学；加入目标数学 → 预留
    students(:student_7_1).join_klass(target_math)
    # 纯新：统计学期首次入班；加入目标数学 → 预留
    students(:student_7_3).join_klass(semester_klasses(:sk_math_2))
    students(:student_7_3).join_klass(target_math)
    # 拓科：上学期数学，统计学期新增英语
    students(:student_7_5).join_klass(semester_klasses(:sk_math_1))
    students(:student_7_5).join_klass(current_eng)
    # 只在目标学期入班：不得进入任何分类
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

    grade_row = report.grade_rows.first
    assert_equal 1, grade_row.new_count
    assert_equal 1, grade_row.expand_count
    assert_equal 0, grade_row.return_count
    assert_equal 2, grade_row.new_total_count
    assert_equal 3, grade_row.active_count

    assert_equal 2, report.new_total_count
    assert_equal 3, report.semester_active_count

    assert_equal [ students(:student_7_3).identity_label ],
      report.detail_entries("new").map { |detail| detail.entry.name }

    expand_entry = report.detail_entries("expand").first
    assert_equal students(:student_7_5).identity_label, expand_entry.entry.name
    assert_equal [ "英语" ], expand_entry.entry.subjects
    assert_equal [ "英语" ], expand_entry.entry.added_subjects
    assert_empty report.detail_entries("return")

    all_names = %w[new expand return].flat_map { |key|
      report.detail_entries(key).map { |detail| detail.entry.name }
    }
    assert_not_includes all_names, students(:student_7_2).identity_label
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

  private
    def create_klass(semester, subject, teacher, seq:)
      SemesterKlass.create!(
        campuse: @campuse, semester:, subject:, teacher:,
        grade: @grade, genre: "TG", seq:, times: 2
      )
    end
end
