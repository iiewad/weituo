require "test_helper"

class StudentKlassHistoryTest < ActiveSupport::TestCase
  setup do
    @student = students(:student_7_1)
    @previous_ks = klass_students(:ks_1)
    @current_ks = klass_students(:ks_2)
  end

  test "lists active enrollments newest semester first and skips archived rows" do
    archived = KlassStudent.create!(semester_klass: semester_klasses(:sk_math_3), student: @student, status: "in")
    archived.archive!

    history = StudentKlassHistory.new(student: @student)

    assert_equal [ @current_ks, @previous_ks ], history.klass_students
  end

  test "groups attendance counts and absent course sequences by enrollment" do
    Attendance.create!(course: courses(:sk_1_course_1), klass_student: @previous_ks, status: "normal")
    Attendance.create!(course: courses(:sk_2_course_1), klass_student: @current_ks, status: "absent")
    Attendance.create!(course: courses(:sk_2_course_2), klass_student: @current_ks, status: "sick_leave")
    Attendance.create!(course: courses(:sk_2_course_3), klass_student: @current_ks, status: "absent")
    Attendance.create!(course: courses(:sk_2_course_4), klass_student: @current_ks, status: "normal")

    history = StudentKlassHistory.new(student: @student)

    assert_equal({ @previous_ks.id => { "normal" => 1 } }, history.attendance_stats.slice(@previous_ks.id))
    assert_equal(
      { "absent" => 2, "sick_leave" => 1, "normal" => 1 },
      history.attendance_stats.fetch(@current_ks.id)
    )
    assert_equal({ @current_ks.id => [ 1, 3 ] }, history.absence_courses)
  end

  test "recent absences are ordered by date and sequence and include leave statuses only" do
    courses(:sk_2_course_1).update!(start_date: Date.new(2026, 12, 1))
    courses(:sk_2_course_2).update!(start_date: Date.new(2026, 12, 10))
    courses(:sk_2_course_3).update!(start_date: Date.new(2026, 12, 5))
    courses(:sk_2_course_4).update!(start_date: Date.new(2026, 12, 20))
    courses(:sk_1_course_2).update!(start_date: Date.new(2026, 11, 1))
    Attendance.create!(course: courses(:sk_2_course_1), klass_student: @current_ks, status: "absent")
    Attendance.create!(course: courses(:sk_2_course_2), klass_student: @current_ks, status: "personal_leave")
    Attendance.create!(course: courses(:sk_2_course_3), klass_student: @current_ks, status: "sick_leave")
    Attendance.create!(course: courses(:sk_2_course_4), klass_student: @current_ks, status: "normal")
    Attendance.create!(course: courses(:sk_1_course_2), klass_student: @previous_ks, status: "absent")

    history = StudentKlassHistory.new(student: @student)
    absences = history.recent_absences

    assert_equal [ 2, 3, 1 ], absences.first(3).map { |row| row.course.seq }
    assert_equal "personal_leave", absences.first.attendance.status
    assert_equal semester_klasses(:sk_math_2), absences.first.semester_klass
    assert_equal 2, absences.last.course.seq
    assert_equal semester_klasses(:sk_math_1), absences.last.semester_klass
    assert_equal 3, history.recent_absences(limit: 3).size
  end

  test "recent absences skip archived enrollments and classes from other campuses" do
    archived = KlassStudent.create!(semester_klass: semester_klasses(:sk_math_3), student: @student, status: "in")
    archived.archive!
    courses(:sk_3_course_1).update!(start_date: Date.new(2026, 12, 15))
    Attendance.create!(course: courses(:sk_3_course_1), klass_student: archived, status: "absent")

    courses(:sk_2_course_1).update!(start_date: Date.new(2026, 12, 1))
    Attendance.create!(course: courses(:sk_2_course_1), klass_student: @current_ks, status: "absent")

    other_campuse = Campuse.create!(school: schools(:school_1), name: "其他校区")
    other_semester = other_campuse.semesters.create!(name: "其他当前学期", seq: 1, current: true)
    other_grade = other_campuse.grades.create!(level: 7, name: "其他七年级")
    other_subject = other_campuse.subjects.create!(code: "MATH", name: "其他数学")
    other_klass = SemesterKlass.create!(
      campuse: other_campuse, semester: other_semester, grade: other_grade, subject: other_subject,
      seq: 1, genre: "TG", times: 1
    )
    other_ks = KlassStudent.create!(semester_klass: other_klass, student: @student, status: "in")
    other_course = other_klass.courses.first
    other_course.update!(start_date: Date.new(2026, 12, 20))
    Attendance.create!(course: other_course, klass_student: other_ks, status: "absent")

    absences = StudentKlassHistory.new(student: @student).recent_absences

    assert_equal [ courses(:sk_2_course_1) ], absences.map(&:course)
  end

  test "recent absences attach matching cross-class makeup records" do
    source_course = courses(:sk_2_course_1)
    source_course.update!(start_date: Date.new(2026, 12, 1))
    Attendance.create!(course: source_course, klass_student: @current_ks, status: "absent")

    host = semester_klasses(:sk_math_3)
    host_course = courses(:sk_3_course_1)
    host_course.update!(start_date: Date.new(2026, 12, 2))
    makeup = MakeupAttendance.create!(semester_klass: host, course: host_course, student: @student)

    absence = StudentKlassHistory.new(student: @student).recent_absences.sole

    assert_equal [ makeup ], absence.makeup_records
    assert_equal host, absence.makeup_records.first.semester_klass
    assert_equal host_course, absence.makeup_records.first.course
  end
end
