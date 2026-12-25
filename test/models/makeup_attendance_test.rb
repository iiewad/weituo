require "test_helper"

class MakeupAttendanceTest < ActiveSupport::TestCase
  setup do
    @source = semester_klasses(:sk_math_2)
    @host = semester_klasses(:sk_math_3)
    @student = students(:student_7_1)
    @source_ks = klass_students(:ks_2)
    @source_course = @source.courses.find_by!(seq: 1)
    @host_course = @host.courses.find_by!(seq: 1)
    @source_course.start!
    @host_course.start!
    @source_attendance = @source_course.attendances.find_by!(klass_student_id: @source_ks.id)
    @source_attendance.mark_absent!
  end

  test "registers a cross-class makeup for a missed source lesson" do
    record = MakeupAttendance.create!(semester_klass: @host, course: @host_course, student: @student)

    assert_equal @source, record.source_semester_klass
    assert_equal @source_course, record.source_course
    assert_equal "absent", @source_attendance.reload.status
  end

  test "keeps an existing leave status on the source lesson" do
    @source_attendance.mark_sick_leave!

    MakeupAttendance.create!(semester_klass: @host, course: @host_course, student: @student)

    assert_equal "sick_leave", @source_attendance.reload.status
  end

  test "rejects a source lesson that is not absent or on leave" do
    @source_attendance.mark_normal!

    record = MakeupAttendance.new(semester_klass: @host, course: @host_course, student: @student)

    assert_not record.valid?
    assert_includes record.errors[:student], "原班该课次不是缺课 / 事假 / 病假，不能登记补课"
  end

  test "rejects a student not enrolled in the same grade and subject" do
    other = Student.create!(name: "无班补课学员", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    record = MakeupAttendance.new(semester_klass: @host, course: @host_course, student: other)

    assert_not record.valid?
    assert_includes record.errors[:student], "不在同年级、同科目的其他班级中"
  end

  test "registers a makeup from a same-grade same-subject class in another genre" do
    source = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "JY", phase: 1, seq: 10, times: 2
    )
    student = students(:student_7_2)
    klass_student = KlassStudent.create!(semester_klass: source, student: student, status: "in")
    source_course = source.courses.find_by!(seq: 1)
    source_course.start!
    source_course.attendances.find_by!(klass_student_id: klass_student.id).mark_absent!

    record = MakeupAttendance.create!(semester_klass: @host, course: @host_course, student: student)

    assert_equal source, record.source_semester_klass
    assert_equal source_course, record.source_course
  end

  test "prefers the missed source class and selects deterministically among multiple candidates" do
    student = students(:student_7_2)
    normal_source = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", phase: 1, seq: 9, times: 2
    )
    missed = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "JY", phase: 1, seq: 10, times: 2
    )
    another_missed = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "XQ", phase: 1, seq: 11, times: 2
    )
    normal_ks = KlassStudent.create!(semester_klass: normal_source, student: student, status: "in")
    missed_ks = KlassStudent.create!(semester_klass: missed, student: student, status: "in")
    another_ks = KlassStudent.create!(semester_klass: another_missed, student: student, status: "in")
    [
      [ normal_source, normal_ks, false ],
      [ missed, missed_ks, true ],
      [ another_missed, another_ks, true ]
    ].each do |klass, klass_student, missed_lesson|
      course = klass.courses.find_by!(seq: 1)
      course.start!
      attendance = course.attendances.find_by!(klass_student_id: klass_student.id)
      attendance.mark_absent! if missed_lesson
    end

    record = MakeupAttendance.create!(semester_klass: @host, course: @host_course, student: student)

    assert_equal missed, record.source_semester_klass
    assert_equal missed.courses.find_by!(seq: 1), record.source_course
  end

  test "rejects a student already in the host class" do
    KlassStudent.create!(semester_klass: @host, student: @student, status: "in")
    record = MakeupAttendance.new(semester_klass: @host, course: @host_course, student: @student)

    assert_not record.valid?
    assert_includes record.errors[:student], "已在本班，无需登记补课"
  end

  test "rejects a duplicate makeup for the same course" do
    MakeupAttendance.create!(semester_klass: @host, course: @host_course, student: @student)
    duplicate = MakeupAttendance.new(semester_klass: @host, course: @host_course, student: @student)

    assert_not duplicate.valid?
    assert_includes duplicate.errors[:student_id], "本课次已登记补课"
  end

  test "rejects an unstarted makeup course" do
    @host_course.update!(start_date: nil)
    record = MakeupAttendance.new(semester_klass: @host, course: @host_course, student: @student)

    assert_not record.valid?
    assert_includes record.errors[:course], "尚未开课"
  end

  test "makeup time label prefers the registered time and falls back to the course date" do
    record = MakeupAttendance.create!(
      semester_klass: @host, course: @host_course, student: @student,
      makeup_at: Time.zone.local(2026, 12, 25, 18, 30)
    )

    assert_equal "2026-12-25 18:30", record.makeup_time_label
    assert_equal "12-25 18:30", record.makeup_time_label(short: true)

    record.update!(makeup_at: nil)
    assert_equal @host_course.start_date.strftime("%Y-%m-%d"), record.makeup_time_label
  end
end
