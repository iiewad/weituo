require "test_helper"

class GradeDirectorOverviewTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @current = semesters(:semester_current)
    @grade_7 = grades(:grade_7)
    @klass_a = semester_klasses(:sk_math_2)
    @klass_b = semester_klasses(:sk_math_3)
  end

  test "unavailable without current semester or authorized grades" do
    assert_not overview(semester: nil).available?
    assert_empty overview(semester: nil).sections
    assert_not overview(grade_ids: []).available?
    assert_empty overview(grade_ids: []).sections
  end

  test "lists only pending leave makeup requests" do
    first_course = @klass_a.courses.find_by!(seq: 1)
    second_course = @klass_a.courses.find_by!(seq: 2)
    first_course.update!(start_date: Date.new(2026, 9, 5))
    second_course.update!(start_date: Date.new(2026, 9, 12))

    pending_student = students(:student_7_1)
    ksen_1 = klass_students(:ks_2)
    Attendance.create!(course: first_course, klass_student: ksen_1, status: "personal_leave")
    Attendance.create!(course: second_course, klass_student: ksen_1, status: "sick_leave")

    # 跨班补课完成的请假不再展示
    completed_student = students(:student_7_2)
    completed_student.join_klass(@klass_a)
    ksen_2 = KlassStudent.find_by!(semester_klass: @klass_a, student: completed_student)
    Attendance.find_by!(course: first_course, klass_student: ksen_2).update!(status: "sick_leave")
    target_course = @klass_b.courses.find_by!(seq: 1)
    target_course.update!(start_date: Date.new(2026, 9, 6))
    MakeupAttendance.create!(
      semester_klass: @klass_b, course: target_course,
      student: completed_student, source_course: first_course
    )

    # 单纯缺课与已补课状态不计入
    absent_student = students(:student_7_3)
    absent_student.join_klass(@klass_a)
    ksen_3 = KlassStudent.find_by!(semester_klass: @klass_a, student: absent_student)
    Attendance.find_by!(course: first_course, klass_student: ksen_3).update!(status: "absent")

    filled_student = students(:student_7_4)
    filled_student.join_klass(@klass_a)
    ksen_4 = KlassStudent.find_by!(semester_klass: @klass_a, student: filled_student)
    Attendance.find_by!(course: first_course, klass_student: ksen_4).update!(status: "filled")

    section = overview.sections[:absence_makeup]

    assert_equal "待补课学员概览", section.title
    assert_equal 1, section.count
    assert_equal({ pending_events: 2 }, section.stats)
    assert_equal [ pending_student ], section.rows.map(&:student)

    row = section.rows.first
    assert_equal 2, row.pending_count
    assert_equal second_course, row.latest_course
    assert_equal @klass_a, row.latest_klass
  end

  test "scopes absence overview to authorized grades" do
    source_course = @klass_a.courses.find_by!(seq: 1)
    source_course.update!(start_date: Date.new(2026, 9, 5))
    Attendance.create!(course: source_course, klass_student: klass_students(:ks_2), status: "personal_leave")

    grade_8_klass = SemesterKlass.create!(
      campuse: @campuse, semester: @current, grade: grades(:grade_8),
      subject: subjects(:math), teacher: teachers(:math_teacher_1), genre: "TG", seq: 20, times: 1
    )
    grade_8_course = grade_8_klass.courses.find_by!(seq: 1)
    grade_8_course.update!(start_date: Date.new(2026, 9, 5))
    grade_8_ks = KlassStudent.create!(
      semester_klass: grade_8_klass, student: students(:student_8_1), status: "in"
    )
    Attendance.create!(course: grade_8_course, klass_student: grade_8_ks, status: "sick_leave")

    grade_7_section = overview(grade_ids: [ @grade_7.id ]).sections[:absence_makeup]
    grade_8_section = overview(grade_ids: [ grades(:grade_8).id ]).sections[:absence_makeup]

    assert_equal [ students(:student_7_1) ], grade_7_section.rows.map(&:student)
    assert_equal [ students(:student_8_1) ], grade_8_section.rows.map(&:student)
  end

  test "warning overview includes the latest home-school score from 1 to 5" do
    student_1 = students(:student_7_1)
    student_2 = students(:student_7_2)
    student_3 = students(:student_7_3)
    student_4 = students(:student_7_4)
    student_5 = students(:student_7_5)
    student_6 = students(:student_7_6)
    [ student_2, student_3, student_4, student_5, student_6 ].each { |student| student.join_klass(@klass_a) }

    create_home_note(student_1, score: 1, happened_at: Time.utc(2026, 12, 1, 9))
    create_home_note(student_1, score: 4, happened_at: Time.utc(2026, 12, 5, 9))

    create_home_note(student_2, score: 2, happened_at: Time.utc(2026, 12, 10, 9))

    create_home_note(student_3, score: 5, happened_at: Time.utc(2026, 12, 9, 9))
    CommunicationNote.create!(
      student: student_3, campuse: @campuse, semester: @current, happened_at: Time.utc(2026, 12, 11, 9),
      channel: "phone", note_type: "sales", student_issue: "销售回访",
      parent_feedback: "", school_plan: "", intention: "interested"
    )

    create_home_note(student_4, score: 1, happened_at: Time.utc(2026, 12, 1, 9))
    create_home_note(student_4, score: 0, happened_at: Time.utc(2026, 12, 5, 9))

    create_home_note(student_5, score: 3, happened_at: Time.utc(2026, 12, 8, 9))
    create_home_note(student_6, score: 1, happened_at: Time.utc(2026, 12, 7, 9))

    # 未入班学员不进入预警概览
    create_home_note(students(:student_7_7), score: 1, happened_at: Time.utc(2026, 12, 12, 9))

    section = overview.sections[:warning]

    assert_equal "预警学员概览", section.title
    assert_equal 5, section.count
    assert_equal({ 1 => 1, 2 => 1, 3 => 1, 4 => 1, 5 => 1 }, section.stats[:score_counts])
    assert_equal [ student_6, student_2, student_5, student_1, student_3 ], section.rows.map(&:student)
    assert_equal [ 1, 2, 3, 4, 5 ], section.rows.map { |row| row.note.score }
  end

  test "transfer overview lists source and target classes from transfer pointers and fallback enrollments" do
    source_course = @klass_a.courses.find_by!(seq: 1)
    source_course.update!(start_date: Date.new(2026, 9, 5))
    source_enrollment = klass_students(:ks_2)
    source_attendance = Attendance.create!(course: source_course, klass_student: source_enrollment, status: "normal")
    KlassTransfer.new(
      source_sk: @klass_a, attendance: source_attendance, target: @klass_b, actor: users(:one)
    ).call

    fallback_student = students(:student_7_2)
    KlassStudent.create!(semester_klass: @klass_a, student: fallback_student, status: "transfer")
    KlassStudent.create!(
      semester_klass: @klass_b, student: fallback_student, status: "in",
      transfer_source_klass: @klass_a, transfer_in_seq: 1
    )

    no_target_student = students(:student_7_3)
    KlassStudent.create!(semester_klass: @klass_a, student: no_target_student, status: "transfer")

    section = overview.sections[:transfer]

    assert_equal "换班（转出）学员概览", section.title
    assert_equal 3, section.count
    assert_equal [ students(:student_7_1), fallback_student, no_target_student ], section.rows.map(&:student)

    first_row = section.rows.first
    assert_equal 1, first_row.moves.size
    assert_equal @klass_a, first_row.moves.first.source_klass
    assert_equal @klass_b, first_row.moves.first.target_klass
    assert_equal Date.new(2026, 9, 5), first_row.moves.first.happened_on

    fallback_row = section.rows.second
    assert_equal @klass_b, fallback_row.moves.first.target_klass
    assert_nil fallback_row.moves.first.happened_on

    assert_nil section.rows.third.moves.first.target_klass
  end

  test "new student overview shows the first three started lessons excluding transfer-in rows" do
    student_1 = students(:student_7_1)
    student_2 = students(:student_7_2)
    student_3 = students(:student_7_3)
    student_4 = students(:student_7_4)
    [ student_2, student_3 ].each { |student| student.join_klass(@klass_a) }
    student_4.join_klass(@klass_b)

    courses = @klass_a.courses.order(:seq).limit(4).to_a
    courses.each_with_index do |course, index|
      course.update!(start_date: Date.new(2026, 9, 5) + index.weeks)
    end
    ksen_2 = KlassStudent.find_by!(semester_klass: @klass_a, student: student_2)
    ksen_3 = KlassStudent.find_by!(semester_klass: @klass_a, student: student_3)
    [ ksen_2, ksen_3 ].each do |enrollment|
      courses.each { |course| Attendance.create!(course: course, klass_student: enrollment, status: "normal") }
    end
    Attendance.find_by!(course: courses[0], klass_student: ksen_2).update!(status: "absent")
    Attendance.find_by!(course: courses[0], klass_student: ksen_3).update!(status: "transfer_in")

    section = overview.sections[:new_students]

    assert_equal "纯新学员（前三次课）概览", section.title
    assert_equal [ student_2, student_3, student_4 ], section.rows.map(&:student)
    assert_not_includes section.rows.map(&:student), student_1
    assert_equal({ attention_count: 1 }, section.stats)

    attention_row = section.rows.first
    assert attention_row.attention?
    assert_equal [ 1, 2, 3 ], attention_row.lessons.map(&:seq)
    assert_equal %w[absent normal normal], attention_row.lessons.map(&:status)

    transfer_in_row = section.rows.second
    assert_not transfer_in_row.attention?
    assert_equal [ 2, 3, 4 ], transfer_in_row.lessons.map(&:seq)
    assert_equal %w[normal normal normal], transfer_in_row.lessons.map(&:status)

    assert_empty section.rows.third.lessons
  end

  test "returns all matching rows without truncation" do
    (1..7).each do |index|
      student = students(:"student_7_#{index}")
      student.join_klass(@klass_a) unless student == students(:student_7_1)
      create_home_note(student, score: 1, happened_at: Time.utc(2026, 12, index, 9))
    end

    section = overview.sections[:warning]

    assert_equal 7, section.count
    assert_equal 7, section.rows.size
  end

  private
    def overview(semester: @current, grade_ids: [ @grade_7.id ])
      GradeDirectorOverview.new(campuse: @campuse, semester: semester, grade_ids: grade_ids)
    end

    def create_home_note(student, score:, happened_at:)
      CommunicationNote.create!(
        student: student, campuse: @campuse, semester: @current, happened_at: happened_at,
        channel: "phone", note_type: "home_school", student_issue: "沟通内容",
        parent_feedback: "", school_plan: "", score: score
      )
    end
end
