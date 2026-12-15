require "test_helper"

class CourseTest < ActiveSupport::TestCase
  test "fixtures init" do
    assert_equal 80, courses.count
  end

  test "course start" do
    course = courses(:sk_1_course_1)
    course.start!
    assert_equal true, course.started?
  end

  test "start creates an attendance for every enrolled student" do
    course = courses(:sk_1_course_1)

    assert_difference -> { course.attendances.count }, 1 do
      course.start!
    end
    assert_equal "normal", course.attendances.find_by!(klass_student_id: klass_students(:ks_1).id).status
    assert_equal Date.today, course.reload.start_date
  end

  test "start is idempotent" do
    course = courses(:sk_1_course_1)
    assert course.start!
    started_on = course.reload.start_date

    assert_no_difference -> { course.attendances.count } do
      assert_not course.start!
    end
    assert_equal started_on, course.reload.start_date
  end

  test "cannot start a later course before earlier ones" do
    sk = semester_klasses(:sk_math_1)
    second = sk.courses.find_by!(seq: 2)

    assert_not second.start!
    assert_not second.reload.started?
    assert_empty second.attendances
  end

  test "starts courses in order" do
    sk = semester_klasses(:sk_math_1)
    first = sk.courses.find_by!(seq: 1)
    second = sk.courses.find_by!(seq: 2)

    assert first.start!
    assert second.start!
    assert second.reload.started?
  end

  test "start keeps quit status for a student who left the class" do
    course = courses(:sk_1_course_1)
    klass_students(:ks_1).mark_out!

    assert_difference -> { course.attendances.count }, 1 do
      course.start!
    end
    assert_equal "quit", course.attendances.find_by!(klass_student_id: klass_students(:ks_1).id).status
    assert_includes semester_klasses(:sk_math_1).klass_students, klass_students(:ks_1)
  end

  test "start keeps transfer status for a transferred student" do
    course = courses(:sk_1_course_1)
    klass_students(:ks_1).mark_transfer!

    course.start!

    assert_equal "transfer", course.attendances.find_by!(klass_student_id: klass_students(:ks_1).id).status
  end

  test "start marks a transferred-in student's pre-entry courses as transfer_in" do
    sk = semester_klasses(:sk_math_1)
    ks = klass_students(:ks_1)
    ks.update!(transfer_source_klass: semester_klasses(:sk_math_2), transfer_in_seq: 3)

    [ 1, 2, 3 ].each { |seq| assert sk.courses.find_by!(seq: seq).start! }

    assert_equal "transfer_in", sk.courses.find_by!(seq: 1).attendances.find_by!(klass_student_id: ks.id).status
    assert_equal "transfer_in", sk.courses.find_by!(seq: 2).attendances.find_by!(klass_student_id: ks.id).status
    assert_equal "normal", sk.courses.find_by!(seq: 3).attendances.find_by!(klass_student_id: ks.id).status
  end

  test "start does not overwrite an existing pre-entry attendance row of a transferred-in student" do
    sk = semester_klasses(:sk_math_1)
    ks = klass_students(:ks_1)
    ks.update!(transfer_source_klass: semester_klasses(:sk_math_2), transfer_in_seq: 3)
    first = sk.courses.find_by!(seq: 1)
    first.attendances.create!(klass_student: ks, status: "absent")

    assert first.start!

    assert_equal "absent", first.attendances.find_by!(klass_student_id: ks.id).status
  end

  test "reschedule moves only the chosen course by default" do
    sk = semester_klasses(:sk_math_1)
    [ 1, 2, 3 ].each { |seq| sk.courses.find_by!(seq: seq).start!(Date.new(2026, 3, seq)) }

    sk.courses.find_by!(seq: 1).reschedule!(Date.new(2026, 4, 1))

    assert_equal [ Date.new(2026, 4, 1), Date.new(2026, 3, 2), Date.new(2026, 3, 3) ],
      sk.courses.where(seq: 1..3).order(:seq).pluck(:start_date)
  end

  test "reschedule cascades over later started courses with the interval" do
    sk = semester_klasses(:sk_math_1)
    [ 1, 2, 3 ].each { |seq| sk.courses.find_by!(seq: seq).start!(Date.new(2026, 3, seq)) }
    attendance_count = Attendance.where(course_id: sk.courses.ids).count

    sk.courses.find_by!(seq: 1).reschedule!(Date.new(2026, 4, 1), cascade: true, interval_days: 10)

    assert_equal [ Date.new(2026, 4, 1), Date.new(2026, 4, 11), Date.new(2026, 4, 21) ],
      sk.courses.where(seq: 1..3).order(:seq).pluck(:start_date)
    # 未开课课次不受影响，考勤记录也不变
    assert_nil sk.courses.find_by!(seq: 4).start_date
    assert_equal attendance_count, Attendance.where(course_id: sk.courses.ids).count
  end

  test "effective classroom follows the class default until overridden" do
    sk = semester_klasses(:sk_math_1)
    course = sk.courses.find_by!(seq: 1)
    sk.update!(classroom: classrooms(:one))

    assert_equal classrooms(:one), course.reload.effective_classroom

    sk.update!(classroom: classrooms(:two))
    assert_equal classrooms(:two), course.reload.effective_classroom

    course.update!(classroom: classrooms(:one))
    sk.update!(classroom: classrooms(:two))
    assert_equal classrooms(:one), course.reload.effective_classroom

    course.update!(classroom: nil)
    assert_equal classrooms(:two), course.reload.effective_classroom
  end

  test "rejects a classroom from another campus or a missing classroom" do
    course = courses(:sk_1_course_1)
    other_campuse = Campuse.create!(school: schools(:school_1), name: "区2")
    foreign = Classroom.create!(campuse: other_campuse, name: "外区教室")

    assert_not course.update(classroom: foreign)
    assert_includes course.errors[:classroom_id], "与班级不属于同一校区"

    course.classroom_id = 999_999
    assert_not course.valid?
    assert_includes course.errors[:classroom_id], "教室不存在"
  end

  test "effective time slot follows the class default until overridden" do
    sk = semester_klasses(:sk_math_1)
    course = sk.courses.find_by!(seq: 1)
    sk.update!(time_slot: time_slots(:one))

    assert_equal time_slots(:one), course.reload.effective_time_slot

    sk.update!(time_slot: time_slots(:two))
    assert_equal time_slots(:two), course.reload.effective_time_slot

    course.update!(time_slot: time_slots(:one))
    sk.update!(time_slot: time_slots(:two))
    assert_equal time_slots(:one), course.reload.effective_time_slot

    course.update!(time_slot: nil)
    assert_equal time_slots(:two), course.reload.effective_time_slot
  end

  test "rejects a time slot from another campus or a missing time slot" do
    course = courses(:sk_1_course_1)
    other_campuse = Campuse.create!(school: schools(:school_1), name: "区2")
    foreign = TimeSlot.create!(campuse: other_campuse, start_time: "14:00", end_time: "15:30")

    assert_not course.update(time_slot: foreign)
    assert_includes course.errors[:time_slot_id], "与班级不属于同一校区"

    course.time_slot_id = 999_999
    assert_not course.valid?
    assert_includes course.errors[:time_slot_id], "时段不存在"
  end
end
