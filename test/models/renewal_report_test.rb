require "test_helper"

class RenewalReportTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @campuse.update!(reserve_min_attendances: 0)
    @source = semesters(:semester_current)
    @target = semesters(:semester_next)
    @grade = grades(:grade_7)
  end

  test "aggregates reserve by subject and genre and classifies new students" do
    target_math = create_klass(@target, subjects(:math), teachers(:math_teacher_1), seq: 10)
    target_eng = create_klass(@target, subjects(:eng), teachers(:eng_teacher_1), seq: 11)

    # 预留：原学期在班、目标学期同科目班在班
    students(:student_7_1).join_klass(target_math)
    students(:student_7_3).join_klass(semester_klasses(:sk_math_2))
    students(:student_7_3).join_klass(target_math)
    students(:student_7_3).join_klass(target_eng)
    # 纯新
    students(:student_7_2).join_klass(target_math)
    # 回流：上上学期在班、原学期缺席、目标学期回归
    students(:student_7_5).join_klass(semester_klasses(:sk_math_1))
    students(:student_7_5).join_klass(target_math)

    report = RenewalReport.new(campuse: @campuse, semester: @source, grade_ids: [ @grade.id ])

    assert_equal 2, report.base_count
    assert_equal 2, report.reserve_count
    assert_equal 1.0, report.reserve_rate
    assert_equal 2, report.reserved_person_count

    subject = report.subject_rows.first
    assert_equal "数学", subject.subject.name
    assert_equal 2, subject.class_count
    assert_equal 2, subject.base_count
    assert_equal 2, subject.reserve_count

    genre = report.genre_rows.first
    assert_equal "提高班", genre.genre
    assert_equal 2, genre.class_count
    assert_equal 2, genre.base_count

    grade_row = report.grade_rows.first
    assert_equal 1, grade_row.new_count
    assert_equal 1, grade_row.expand_count
    assert_equal 1, grade_row.return_count
    assert_equal 3, grade_row.new_total_count
    assert_equal 4, grade_row.active_count

    assert_equal 3, report.new_total_count
    assert_equal 4, report.target_active_count

    new_entry = report.detail_entries("new").first
    assert_equal students(:student_7_2).identity_label, new_entry.entry.name
    assert_equal [ "数学" ], new_entry.entry.subjects
    assert_empty new_entry.entry.added_subjects

    expand_entry = report.detail_entries("expand").first
    assert_equal [ "数学", "英语" ].sort, expand_entry.entry.subjects.sort
    assert_equal [ "英语" ], expand_entry.entry.added_subjects

    return_entry = report.detail_entries("return").first
    assert_equal [ "数学" ], return_entry.entry.subjects
    assert_equal [ "数学" ], return_entry.entry.added_subjects
  end

  test "handles a source semester without a next semester" do
    report = RenewalReport.new(campuse: @campuse, semester: @target, grade_ids: [ @grade.id ])

    assert_nil report.target_semester
    assert_equal 0, report.reserve_count
    assert_equal 0, report.new_total_count
    assert_equal 0, report.target_active_count
    assert_equal 0, report.category_rows.sum(&:count)
  end

  private
    def create_klass(semester, subject, teacher, seq:)
      SemesterKlass.create!(
        campuse: @campuse, semester:, subject:, teacher:,
        grade: @grade, genre: "TG", seq:, times: 2
      )
    end
end
